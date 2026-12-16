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
import { and, eq, isNotNull, isNull, lte, sql } from 'drizzle-orm';
import { activities, attendanceSessions, courses, createDb } from '../../db';
import type { Env } from '../../env';
import { bumpVersion } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { log } from '../../lib/log';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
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
  const [del] = await db.batch([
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
  if (del.meta.changes === 0) return; // concurrent delete already happened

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
      // SDD §22.62: taken out of the archive after its term ended, the course stays out until it moves to a new term.
      ...(archived ? {} : { autoArchive: sql`CASE WHEN ${courses.termEndsAt} <= ${t} THEN 0 ELSE ${courses.autoArchive} END` }),
      updatedAt: t,
      rev: sql`${courses.rev} + 1`,
    })
    .where(and(eq(courses.id, cid), isNull(courses.deletedAt), archived ? isNull(courses.archivedAt) : isNotNull(courses.archivedAt)));
  // Guarded on this request having archived the course, so an idempotent repeat changes nothing.
  const [upd] = archived
    ? await db.batch([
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
    : await db.batch([archive]);
  if (upd.meta.changes > 0) {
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

/**
 * SDD §22.62: a course whose term has ended is archived the first time anyone reaches it afterwards (requireCourseRole,
 * the course lists), so no cron runs for it and nothing is written for a course nobody opens. Same effects as the
 * owner's archive (scheduled attendance cancelled, live units closed, caches bumped), audited with no actor; the DO is
 * only called when D1 says it has open units. Guarded on the term having ended and the course not being kept open, so a
 * repeat (or a race with the owner) changes nothing. True when this call archived it.
 */
export async function archiveEndedTerm(env: Env, cid: string): Promise<boolean> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const [upd] = await db.batch([
    db
      .update(courses)
      .set({ archivedAt: t, updatedAt: t, rev: sql`${courses.rev} + 1` })
      .where(
        and(
          eq(courses.id, cid),
          isNull(courses.deletedAt),
          isNull(courses.archivedAt),
          eq(courses.autoArchive, true),
          lte(courses.termEndsAt, t),
        ),
      ),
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
  ]);
  if (upd.meta.changes === 0) return false;
  await auditInsert(db, {
    actorId: null,
    courseId: cid,
    action: 'course.archive',
    targetType: 'course',
    targetId: cid,
    details: { reason: 'term_ended' },
  });
  try {
    const units = await liveUnits(env, cid);
    if (units.length > 0) await teardownCourseLive(env, cid, 'archive');
  } catch (e) {
    log('error', { msg: 'course.archive_teardown_failed', course_id: cid, err: e instanceof Error ? e.message : String(e) });
  }
  // One KV write for the course itself. Members' course lists are not bumped (up to 1000 writes a course, all on the
  // same day at the end of a term, past the free tier's ~1000 a day): their active list already leaves out a course
  // whose term is over, and the archived list catches up within the 5-minute cache.
  try {
    await bumpVersion(env, courseNs(cid));
  } catch (e) {
    log('warn', { msg: 'course.archive_cache_bump_failed', course_id: cid, err: String(e) });
  }
  return true;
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
 * Before the scheduled jobs run (SDD §22.62): archives the courses whose term is over and that have scheduled work due
 * (an attendance sheet, an activity play, an exam make-up). A course nobody opened after its term is then archived
 * here, and the jobs give its work up as they do for any archived course. Courses with nothing due wait for their
 * first request. Returns how many it archived.
 */
export async function archiveEndedTermsWithDueWork(env: Env, t: number): Promise<number> {
  const { results } = await env.UNICOU_DB.prepare(
    `SELECT c.id FROM courses c
      WHERE c.deleted_at IS NULL AND c.archived_at IS NULL AND c.auto_archive = 1 AND c.term_ends_at <= ?1
        AND (EXISTS (SELECT 1 FROM attendance_sessions s WHERE s.course_id = c.id AND s.status = 'scheduled'
                       AND s.deleted_at IS NULL AND s.scheduled_open_at <= ?1)
             OR EXISTS (SELECT 1 FROM activities a WHERE a.course_id = c.id AND a.status = 'scheduled'
                       AND a.deleted_at IS NULL AND a.scheduled_open_at <= ?1)
             OR EXISTS (SELECT 1 FROM exam_windows w JOIN activities e ON e.id = w.activity_id AND e.run_no = w.run_no
                       WHERE e.course_id = c.id AND e.deleted_at IS NULL AND w.makeup_starts_at <= ?1 AND w.makeup_ends_at > ?1))
      LIMIT ?2`,
  )
    .bind(t, POLICY.CRON_BATCH_LIMIT)
    .all<{ id: string }>();
  let archived = 0;
  for (const r of results) if (await archiveEndedTerm(env, r.id)) archived++;
  return archived;
}
