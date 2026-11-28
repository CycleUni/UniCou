/** Thin wrapper around CourseLive RPC (SDD §10.2): stub lookup + RpcResult → AppError mapping. */
import type { Env } from '../../env';
import type { CourseLive } from '../../durable-objects/live/CourseLive';
import { liveObjectName } from '../../durable-objects/live/CourseLive';
import type { RpcResult } from '../../durable-objects/live/protocol';
import { AppError, ERROR_CODES, type ErrorCode } from '../../lib/errors';

export function liveStub(env: Env, courseId: string): DurableObjectStub<CourseLive> {
  return env.UNICOU_COURSE_LIVE.get(env.UNICOU_COURSE_LIVE.idFromName(liveObjectName(courseId)));
}

export function unwrap<T>(r: RpcResult<T>): T {
  if (r.ok) return r.value;
  const code: ErrorCode = r.code in ERROR_CODES ? (r.code as ErrorCode) : 'common.errInternal';
  throw new AppError(code, r.extra ? { extra: r.extra } : {});
}

/** Best-effort notification; a failed push must never fail the write that triggered it. */
export async function notifyRosterChanged(env: Env, courseId: string): Promise<void> {
  try {
    unwrap(await liveStub(env, courseId).rosterChanged({ courseId }));
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'live.roster_notify_failed', course_id: courseId, err: String(e) }));
  }
}

/** Users connected to the course's live socket (push online-exclusion, SDD §14.2). Errors → empty set. */
export async function onlineUserIds(env: Env, courseId: string): Promise<Set<string>> {
  try {
    return new Set(unwrap(await liveStub(env, courseId).onlineUsers()));
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'live.online_query_failed', course_id: courseId, err: String(e) }));
    return new Set();
  }
}

/** Open units (attendance / activity ids) of the course the student already did (GET /me/home). Errors → empty set. */
export async function doneUnitIds(env: Env, courseId: string, userId: string, unitIds: string[]): Promise<Set<string>> {
  try {
    return new Set(unwrap(await liveStub(env, courseId).doneUnits({ userId, unitIds })));
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'live.done_query_failed', course_id: courseId, err: String(e) }));
    return new Set();
  }
}
