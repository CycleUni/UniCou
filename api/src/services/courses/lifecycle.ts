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
import type { Env } from '../../env';
import { bumpVersion } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { log } from '../../lib/log';
import { now } from '../../lib/time';
import type { UnitKind } from '../../durable-objects/live/store';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { liveStub, unwrap } from '../live/liveClient';
import { bumpStatsRevStmt } from '../roster/members';
import { bumpMemberCourseLists, courseNs, loadCourseView, toCourseJson } from './courses';
import type { CourseRole } from './membership';

/** D1's view of the course's live units (anything the DO may still hold open). */
async function liveUnits(env: Env, cid: string): Promise<{ unitId: string; kind: UnitKind }[]> {
  const { results } = await env.DB.prepare(
    `SELECT id, 'activity' AS kind FROM activities WHERE course_id = ?1 AND status = 'open'
     UNION ALL SELECT id, 'attendance' FROM attendance_sessions WHERE course_id = ?1 AND status = 'open'`,
  )
    .bind(cid)
    .all<{ id: string; kind: UnitKind }>();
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
  const [del] = await env.DB.batch([
    env.DB.prepare(
      `UPDATE courses SET deleted_at = ?1, join_code_enabled = 0, updated_at = ?1, rev = rev + 1 WHERE id = ?2 AND deleted_at IS NULL`,
    ).bind(t, cid),
    env.DB.prepare(
      `UPDATE attendance_sessions SET status = 'cancelled', status_changed_at = ?1 WHERE course_id = ?2 AND status = 'scheduled'`,
    ).bind(t, cid),
    bumpStatsRevStmt(env, cid),
    auditStmt(env, { actorId, courseId: cid, action: 'course.delete', targetType: 'course', targetId: cid, ...meta }),
  ]);
  if ((del?.meta.changes ?? 0) === 0) return; // concurrent delete already happened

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
 * Unarchive only clears archived_at; cancelled scheduled sheets are not restored.
 */
export async function setCourseArchived(env: Env, cid: string, role: CourseRole, archived: boolean, actorId: string, meta: RequestMeta) {
  const t = now();
  const stmts: D1PreparedStatement[] = [
    env.DB.prepare(
      `UPDATE courses SET archived_at = ?1, updated_at = ?2, rev = rev + 1
        WHERE id = ?3 AND deleted_at IS NULL AND archived_at IS ${archived ? 'NULL' : 'NOT NULL'}`,
    ).bind(archived ? t : null, t, cid),
  ];
  // Guarded on this request having archived the course, so an idempotent repeat changes nothing.
  if (archived)
    stmts.push(
      env.DB.prepare(
        `UPDATE attendance_sessions SET status = 'cancelled', status_changed_at = ?1
          WHERE course_id = ?2 AND status = 'scheduled' AND (SELECT archived_at FROM courses WHERE id = ?2) = ?1`,
      ).bind(t, cid),
    );
  const [upd] = await env.DB.batch(stmts);
  if ((upd?.meta.changes ?? 0) > 0) {
    await auditStmt(env, {
      actorId,
      courseId: cid,
      action: archived ? 'course.archive' : 'course.unarchive',
      targetType: 'course',
      targetId: cid,
      ...meta,
    }).run();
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
