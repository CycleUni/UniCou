/** Thin wrapper around CourseLive RPC (SDD §10.2): stub lookup + RpcResult → AppError mapping. */
import type { Env } from '../../env';
import type { CourseLive } from '../../durable-objects/live/CourseLive';
import { liveObjectName } from '../../durable-objects/live/CourseLive';
import type { RpcResult } from '../../durable-objects/live/protocol';
import { wakeJobs } from '../../lib/jobAlarm';
import { AppError, ERROR_CODES, type ErrorCode } from '../../lib/errors';

/**
 * CourseLive calls that open, close, extend or re-time a unit: the time-driven jobs (the sweeper, make-up starts) may have
 * new work, so a successful one wakes the JobAlarm. Read and answer calls (snapshot, submitAnswer, …) never do: they are
 * the bulk of the traffic, and a wake is one more DO request. A unit opened by a cron run itself wakes nothing (quietEnv).
 */
export const WAKING_CALLS = new Set<string>([
  'openAttendance',
  'closeAttendance',
  'openActivity',
  'closeActivity',
  'updateActivityLive',
  'startDiscussion',
  'holdForDecision',
  'resetActivity',
  'endClassSession',
  'openMakeup',
  'syncExamWindows',
  'teardown',
]);

/** The bare stub (no wake), for tests that drive the DO directly (runInDurableObject and friends need the real object). */
export function rawLiveStub(env: Env, courseId: string): DurableObjectStub<CourseLive> {
  return env.UNICOU_COURSE_LIVE.get(env.UNICOU_COURSE_LIVE.idFromName(liveObjectName(courseId)));
}

export function liveStub(env: Env, courseId: string): DurableObjectStub<CourseLive> {
  return new Proxy(rawLiveStub(env, courseId), {
    get(target, prop) {
      if (typeof prop !== 'string' || !WAKING_CALLS.has(prop)) {
        const value: unknown = Reflect.get(target, prop);
        // Native methods (fetch) need the real stub as `this`; bind without touching the value's own properties (an
        // RPC stub would treat `.bind` as a remote name).
        return typeof value === 'function' ? (Function.prototype.bind.call(value, target) as unknown) : value;
      }
      const call: unknown = Reflect.get(target, prop);
      return async (...args: unknown[]) => {
        const result: unknown = await Reflect.apply(call as (...a: unknown[]) => Promise<unknown>, target, args);
        if ((result as { ok?: unknown } | null)?.ok === true) await wakeJobs(env);
        return result;
      };
    },
  });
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
