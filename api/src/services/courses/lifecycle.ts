/**
 * Course deletion (T-CRS-05; SDD §6.6, §10.2 teardown) and archive (SDD §22.11).
 *
 * Deletion — owner only, recent sign-in (route guards):
 *  1. Soft delete in one batch: courses.deleted_at, join code disabled, scheduled attendance cancelled,
 *     stats_rev bumped, audit `course.delete`. requireCourseRole treats the course as gone at once, so
 *     no new unit can be opened and no answer/check-in reaches the DO through the API afterwards.
 *  2. CourseLive.teardown: every open unit begins closing with reason `course_deleted` (settlement to D1
 *     continues on DO alarms — accepted data is never dropped), then every socket is closed with 4010.
 *     A failed teardown is logged; the live sweeper retries teardown for deleted courses with live units.
 *  3. Cache invalidation for the course and every member's "my courses" list.
 */
import { and, eq, isNotNull, isNull, lte, or, sql, type SQL } from 'drizzle-orm';
import { activities, attendanceSessions, auditEvents, courses, createDb, runBatch, writtenRows } from '../../db';
import type { Env } from '../../env';
import { bumpVersion } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { log } from '../../lib/log';
import { POLICY } from '../../lib/policy';
import { jsonCol, jsonRows, jsonValue } from '../../lib/sql';
import { DAY, now } from '../../lib/time';
import type { UnitKind } from '../../durable-objects/live/store';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { liveStub, unwrap } from '../live/liveClient';
import { bumpStatsRev } from '../roster/members';
import { bumpMemberCourseLists, courseNs, loadCourseView, toCourseJson } from './courses';
import type { CourseRole } from './membership';

/** D1's view of the course's live units (anything the DO may still hold open). */
async function liveUnits(env: Env, cid: string): Promise<{ unitId: string; kind: UnitKind }[]> {
  const db = createDb(env.UNICOU_DB);
  const results = await db
    .select({ id: activities.id, kind: sql<UnitKind>`'activity'` })
    .from(activities)
    .where(and(eq(activities.courseId, cid), eq(activities.status, 'open')))
    .unionAll(
      db
        .select({ id: attendanceSessions.id, kind: sql<UnitKind>`'attendance'` })
        .from(attendanceSessions)
        .where(and(eq(attendanceSessions.courseId, cid), eq(attendanceSessions.status, 'open'))),
    );
  return results.map((r) => ({ unitId: r.id, kind: r.kind }));
}

/**
 * Close live units and kick sockets (idempotent). Throws on RPC failure. `delete` also makes the DO refuse
 * new opens for good; `archive` closes units with reason `manual` and leaves the DO usable after unarchive.
 */
export async function teardownCourseLive(
  env: Env,
  cid: string,
  mode: 'delete' | 'archive' = 'delete',
): Promise<{ closed: string[]; kicked: number }> {
  const units = await liveUnits(env, cid);
  const reason = mode === 'delete' ? 'course_deleted' : 'course_archived';
  return unwrap(await liveStub(env, cid).teardown({ courseId: cid, reason, units }));
}

export async function deleteCourse(env: Env, cid: string, actorId: string, meta: RequestMeta): Promise<void> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const [del] = await runBatch(db, [
    db
      .update(courses)
      .set({ deletedAt: t, joinCodeEnabled: false, updatedAt: t, rev: sql`${courses.rev} + 1` })
      .where(and(eq(courses.id, cid), isNull(courses.deletedAt))),
    db
      .update(attendanceSessions)
      .set({ status: 'cancelled', statusChangedAt: t })
      .where(and(eq(attendanceSessions.courseId, cid), eq(attendanceSessions.status, 'scheduled'))),
    bumpStatsRev(db, cid),
    auditInsert(db, { actorId, courseId: cid, action: 'course.delete', targetType: 'course', targetId: cid, ...meta }),
  ]);
  if (writtenRows(del) === 0) return; // concurrent delete already happened

  try {
    const res = await teardownCourseLive(env, cid);
    log('info', { msg: 'course.teardown', course_id: cid, closed: res.closed.length, kicked: res.kicked });
  } catch (e) {
    log('error', { msg: 'course.teardown_failed', course_id: cid, err: e instanceof Error ? e.message : String(e) });
  }
  try {
    await bumpVersion(env, courseNs(cid));
    await bumpMemberCourseLists(env, cid);
  } catch (e) {
    log('warn', { msg: 'course.delete_cache_bump_failed', course_id: cid, err: String(e) });
  }
}

/**
 * POST /courses/{cid}/archive | /unarchive (SDD §22.11). Owner only (route guard). Idempotent: an archived
 * course stays as it is (200, no audit). Archive cancels scheduled attendance and tears down live units like a
 * delete (close reason `manual`; the DO stays usable), but the course, its join code and its data are kept:
 * the course leaves the default lists, home and timetable, and requireActiveCourse refuses writes (409).
 * Unarchive only clears archived_at; cancelled scheduled sheets are not restored. A course whose primary teacher
 * deleted their account cannot be unarchived until a new one is assigned (409 courses.errOwnerDeleted, SDD §22.39).
 */
export async function setCourseArchived(env: Env, cid: string, role: CourseRole, archived: boolean, actorId: string, meta: RequestMeta) {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  if (!archived) {
    const [c] = await db.select({ gone: courses.ownerDeletedAt }).from(courses).where(eq(courses.id, cid)).limit(1);
    if (c !== undefined && c.gone !== null) throw new AppError('courses.errOwnerDeleted');
  }
  const archive = db
    .update(courses)
    .set({
      archivedAt: archived ? t : null,
      // SDD §22.62: taken out of the archive after its term ended, the course stays out until it moves to a new term. One
      // with no end (SDD §22.71) keeps auto_archive: the updated_at written here starts its year again.
      ...(archived ? {} : { autoArchive: sql`CASE WHEN ${courses.termEndsAt} <= ${t} THEN 0 ELSE ${courses.autoArchive} END` }),
      updatedAt: t,
      rev: sql`${courses.rev} + 1`,
    })
    .where(and(eq(courses.id, cid), isNull(courses.deletedAt), archived ? isNull(courses.archivedAt) : isNotNull(courses.archivedAt)));
  // Guarded on this request having archived the course, so an idempotent repeat changes nothing.
  const [upd] = archived
    ? await runBatch(db, [
        archive,
        db
          .update(attendanceSessions)
          .set({ status: 'cancelled', statusChangedAt: t })
          .where(
            and(
              eq(attendanceSessions.courseId, cid),
              eq(attendanceSessions.status, 'scheduled'),
              sql`(SELECT ${courses.archivedAt} FROM ${courses} WHERE ${courses.id} = ${cid}) = ${t}`,
            ),
          ),
      ])
    : await runBatch(db, [archive]);
  if (writtenRows(upd) > 0) {
    await auditInsert(db, {
      actorId,
      courseId: cid,
      action: archived ? 'course.archive' : 'course.unarchive',
      targetType: 'course',
      targetId: cid,
      ...meta,
    });
    if (archived) {
      try {
        const res = await teardownCourseLive(env, cid, 'archive');
        log('info', { msg: 'course.archive_teardown', course_id: cid, closed: res.closed.length, kicked: res.kicked });
      } catch (e) {
        // The live sweeper retries teardown for archived courses that still have live units.
        log('error', { msg: 'course.archive_teardown_failed', course_id: cid, err: e instanceof Error ? e.message : String(e) });
      }
    }
    try {
      await bumpVersion(env, courseNs(cid));
      await bumpMemberCourseLists(env, cid);
    } catch (e) {
      log('warn', { msg: 'course.archive_cache_bump_failed', course_id: cid, err: String(e) });
    }
  }
  const view = await loadCourseView(env, cid);
  if (view === null) throw new AppError('common.errNotFound');
  return toCourseJson(view.row, role, view);
}

/** Courses archived per statement batch of archiveWhere; json_each takes them in one parameter. */
const ARCHIVE_BATCH = 500;
/** Batches per run: 2 D1 calls each, well inside the Free plan's 50 per invocation. */
const ARCHIVE_ROUNDS = 10;

/**
 * The daily archive of courses whose term, or dates picked by hand, are over (SDD §22.62, §22.71): every active course with
 * auto_archive on whose term_ends_at has passed, or only those of [only]. Returns how many it archived.
 */
export async function archiveEndedTerms(env: Env, t: number, only?: readonly string[]): Promise<number> {
  const over = and(
    lte(courses.termEndsAt, t),
    only === undefined ? undefined : sql`${courses.id} IN (SELECT ${jsonValue('o')} FROM ${jsonRows(JSON.stringify(only), 'o')})`,
  );
  return archiveWhere(env, t, over, 'term_ended');
}

/**
 * The daily archive of courses with no end that nobody has used for COURSE_IDLE_DAYS (SDD §22.71). Nothing records "last
 * used" (that would be a write per request): the course row's own updated_at narrows it down (ix_courses_open_idle), then
 * each table is asked, through its course index, for one row that is newer. A live answer needs no look of its own: opening
 * and closing a unit both move its status_changed_at, and no unit stays open past its hard cap. Taking a course out of
 * the archive sets updated_at, so its year starts again.
 */
export async function archiveInactiveCourses(env: Env, t: number): Promise<number> {
  const since = t - POLICY.COURSE_IDLE_DAYS * DAY;
  // Raw names: drizzle leaves columns unqualified in sql``, and every table here has an id and a course_id.
  const none = (rows: SQL) => sql`NOT EXISTS (SELECT 1 FROM ${rows})`;
  const idle = and(
    // Literals, so that the partial index matches whatever plan is made.
    sql`"courses"."date_mode" = 'open'`,
    lte(courses.updatedAt, since),
    or(isNull(courses.termStartsAt), lte(courses.termStartsAt, since)),
    none(sql`activities x WHERE x.course_id = "courses"."id" AND x.deleted_at IS NULL
      AND (x.updated_at > ${since} OR x.status_changed_at > ${since} OR x.scheduled_open_at > ${since})`),
    none(sql`attendance_sessions x WHERE x.course_id = "courses"."id" AND x.deleted_at IS NULL
      AND (x.created_at > ${since} OR x.status_changed_at > ${since} OR x.scheduled_open_at > ${since})`),
    none(sql`class_sessions x WHERE x.course_id = "courses"."id" AND x.started_at > ${since}`),
    none(sql`announcements x WHERE x.course_id = "courses"."id" AND x.deleted_at IS NULL AND x.updated_at > ${since}`),
    none(sql`assignments x WHERE x.course_id = "courses"."id" AND x.deleted_at IS NULL
      AND (x.updated_at > ${since} OR x.due_at > ${since})`),
    none(sql`assignments x JOIN assignment_submissions s ON s.assignment_id = x.id
      WHERE x.course_id = "courses"."id" AND x.deleted_at IS NULL AND (s.submitted_at > ${since} OR s.graded_at > ${since})`),
    none(sql`discussion_topics x WHERE x.course_id = "courses"."id" AND x.deleted_at IS NULL AND x.updated_at > ${since}`),
    none(sql`discussion_topics x JOIN discussion_replies r ON r.topic_id = x.id AND r.deleted_at IS NULL
      WHERE x.course_id = "courses"."id" AND x.deleted_at IS NULL AND r.created_at > ${since}`),
    none(sql`course_messages x WHERE x.course_id = "courses"."id" AND x.created_at > ${since}`),
    none(sql`slide_decks x WHERE x.course_id = "courses"."id" AND x.created_at > ${since}`),
    none(sql`course_members x WHERE x.course_id = "courses"."id" AND x.created_at > ${since}`),
  );
  return archiveWhere(env, t, idle, 'inactive');
}

/**
 * Archives every active course with auto_archive on that matches [match]. Set-based, so a whole term's courses take a few D1
 * calls: per batch, one SELECT of ids, then one batch that archives them, cancels their scheduled attendance and writes
 * one audit row each (actor null, [reason]). No KV writes (the course caches expire within 5 minutes) and no Durable
 * Object call (the live sweeper tears down any unit an archived course still has open). Returns how many it archived.
 */
async function archiveWhere(env: Env, t: number, match: SQL | undefined, reason: 'term_ended' | 'inactive'): Promise<number> {
  const db = createDb(env.UNICOU_DB);
  const details = JSON.stringify({ reason });
  // archived_at / deleted_at as IS NULL: the predicate of ix_courses_open_idle.
  const due = and(isNull(courses.deletedAt), isNull(courses.archivedAt), eq(courses.autoArchive, true), match);
  let total = 0;
  for (let round = 0; round < ARCHIVE_ROUNDS; round++) {
    const ids = await db.select({ id: courses.id }).from(courses).where(due).limit(ARCHIVE_BATCH);
    if (ids.length === 0) break;
    const payload = JSON.stringify(ids.map((r) => ({ id: r.id, audit_id: uuidv7() })));
    const picked = sql`${courses.id} IN (SELECT ${jsonCol('j', 'id')} FROM ${jsonRows(payload, 'j', ['audit_id', 'id'])})`;
    const [upd] = await runBatch(db, [
      db
        .update(courses)
        .set({ archivedAt: t, updatedAt: t, rev: sql`${courses.rev} + 1` })
        .where(and(due, picked)),
      db
        .update(attendanceSessions)
        .set({ status: 'cancelled', statusChangedAt: t })
        .where(
          and(
            eq(attendanceSessions.status, 'scheduled'),
            sql`${attendanceSessions.courseId} IN (SELECT ${courses.id} FROM ${courses} WHERE ${picked} AND ${courses.archivedAt} = ${t})`,
          ),
        ),
      db.insert(auditEvents).select(
        sql`SELECT ${jsonCol('j', 'audit_id')}, NULL, c.id, 'course.archive', 'course', c.id, ${details}, NULL, NULL, ${t}
              FROM ${jsonRows(payload, 'j', ['audit_id', 'id'])} JOIN ${courses} c ON c.id = ${jsonCol('j', 'id')} AND c.archived_at = ${t}`,
      ),
    ]);
    total += writtenRows(upd);
    if (ids.length < ARCHIVE_BATCH) break;
  }
  if (total > 0) log('info', { msg: 'course.auto_archive', reason, courses: total });
  return total;
}

/**
 * The primary teacher's account is being deleted (a UniAuth `account.deleted` event, SDD §22.39): every course of
 * theirs is archived and marked, so it stays read-only until a platform admin assigns a new teacher. Co-teachers keep
 * their seats but do not take over. Safe to run again.
 */
export async function archiveCoursesOfDeletedTeacher(env: Env, userId: string): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const owned = and(eq(courses.ownerId, userId), isNull(courses.deletedAt));
  await db
    .update(courses)
    .set({ ownerDeletedAt: now(), rev: sql`${courses.rev} + 1`, updatedAt: now() })
    .where(and(owned, isNull(courses.ownerDeletedAt)));
  for (const { id } of await db.select({ id: courses.id }).from(courses).where(owned)) {
    await setCourseArchived(env, id, 'owner', true, userId, {});
  }
}

/**
 * Before the scheduled jobs run (SDD §22.62): the daily run archives every ended term at 03:00, but work scheduled
 * between a term's end and that run would still start. So the courses whose term is over and that have scheduled work
 * due (an attendance sheet, an activity play, an exam make-up) are archived here first, the same way
 * (archiveEndedTerms), and the jobs give their work up as they do for any archived course. Returns how many it archived.
 */
export async function archiveEndedTermsWithDueWork(env: Env, t: number): Promise<number> {
  const results = await createDb(env.UNICOU_DB).execute<{ id: string }>(
    sql`SELECT c.id FROM courses c
      WHERE c.deleted_at IS NULL AND c.archived_at IS NULL AND c.auto_archive = 1 AND c.term_ends_at <= ${t}
        AND (EXISTS (SELECT 1 FROM attendance_sessions s WHERE s.course_id = c.id AND s.status = 'scheduled'
                       AND s.deleted_at IS NULL AND s.scheduled_open_at <= ${t})
             OR EXISTS (SELECT 1 FROM activities a WHERE a.course_id = c.id AND a.status = 'scheduled'
                       AND a.deleted_at IS NULL AND a.scheduled_open_at <= ${t})
             OR EXISTS (SELECT 1 FROM exam_windows w JOIN activities e ON e.id = w.activity_id AND e.run_no = w.run_no
                       WHERE e.course_id = c.id AND e.deleted_at IS NULL AND w.makeup_starts_at <= ${t} AND w.makeup_ends_at > ${t}))
      LIMIT ${POLICY.CRON_BATCH_LIMIT}`,
  );
  if (results.length === 0) return 0;
  return archiveEndedTerms(
    env,
    t,
    results.map((r) => r.id),
  );
}
