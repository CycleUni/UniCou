/**
 * Course deletion (T-CRS-05; SDD §6.6, §10.2 teardown). Owner only, recent sign-in (route guards).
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
import { log } from '../../lib/log';
import { now } from '../../lib/time';
import type { UnitKind } from '../../durable-objects/live/store';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { liveStub, unwrap } from '../live/liveClient';
import { bumpStatsRevStmt } from '../roster/members';
import { bumpMemberCourseLists, courseNs } from './courses';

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

/** Close live units and kick sockets (idempotent). Throws on RPC failure. */
export async function teardownCourseLive(env: Env, cid: string): Promise<{ closed: string[]; kicked: number }> {
  const units = await liveUnits(env, cid);
  return unwrap(await liveStub(env, cid).teardown({ courseId: cid, reason: 'course_deleted', units }));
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
