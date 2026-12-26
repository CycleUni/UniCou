/** Thin wrapper around CourseLive RPC (SDD §10.2): stub lookup + RpcResult → AppError mapping. */
import type { Env } from '../../env';
import type { CourseLive } from '../../durable-objects/live/CourseLive';
import { liveObjectName } from '../../durable-objects/live/CourseLive';
import { userLiveName } from '../../durable-objects/live/UserLive';
import type { HomeHintSpec } from '../../durable-objects/live/homeHints';
import type { ContentTarget, ContentType, CourseChangedScope, RpcResult } from '../../durable-objects/live/protocol';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { wakeJobsLater } from '../../lib/jobAlarm';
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
  'requestDeleteUnit',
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
        // Off the response path (waitUntil): the unit already moved; a lost wake is reconciled hourly.
        if ((result as { ok?: unknown } | null)?.ok === true) wakeJobsLater(env);
        return result;
      };
    },
  });
}

/** Whether the object refused with `code`. (The RPC types leave the refusal out of a result, so it cannot be narrowed to.) */
export const refusedWith = (r: RpcResult<unknown>, code: ErrorCode): boolean => !r.ok && r.code === code;

export function unwrap<T>(r: RpcResult<T>): T {
  if (r.ok) return r.value;
  const code: ErrorCode = r.code in ERROR_CODES ? (r.code as ErrorCode) : 'common.errInternal';
  throw new AppError(code, r.extra ? { extra: r.extra } : {});
}

/**
 * What a roster write tells the course's sockets (SDD 9.4.4), in ONE DO call. Staff always hear `roster` (rows, staff, TAs); `groups`
 * adds a `groups` hint for everyone (students see groups); `users` are members whose own standing changed (removed, audit flag):
 * each gets a `roster` hint on their own sockets; `kick` closes the sockets of members the write removed, after their hint.
 * A bulk removal over LIVE_ROSTER_USER_HINT_MAX only closes the sockets. Best effort: a failed push never fails the write.
 */
export async function notifyRosterChanged(
  env: Env,
  courseId: string,
  o: { groups?: boolean; users?: readonly string[]; kick?: readonly string[] } = {},
): Promise<void> {
  try {
    const own = (o.users ?? []).slice(0, POLICY.LIVE_ROSTER_USER_HINT_MAX);
    const batches: ContentTarget[][] = [
      [
        ...changedTargets(courseId, { scope: 'roster', audience: 'staff' }),
        ...own.flatMap((u) => changedTargets(courseId, { scope: 'roster', audience: `user:${u}` })),
      ],
    ];
    if (o.groups === true) batches.push(changedTargets(courseId, { scope: 'groups', audience: 'both' }));
    const kick = o.kick !== undefined && o.kick.length > 0 ? { userIds: [...o.kick], code: 4003 as const } : undefined;
    unwrap(await liveStub(env, courseId).rosterChanged({ courseId, batches, ...(kick === undefined ? {} : { kick }) }));
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'live.roster_notify_failed', course_id: courseId, err: String(e) }));
  }
}

/** The groups (their members or names) of a course changed: staff and students both see groups, so both hear one `groups` hint. */
export const notifyGroupsChanged = (env: Env, courseId: string): Promise<void> =>
  notifyCourseChanged(env, courseId, { scope: 'groups', audience: 'both' });

const clip = (text: string, n: number = POLICY.LIVE_HINT_TITLE_MAX) => Array.from(text).slice(0, n).join('');

/**
 * Tell the sockets of a course that an announcement, a discussion or a direct message changed (one DO call, after the write
 * committed, no DB read). Best effort: no socket open costs nothing, and a failure only means clients catch up on their next
 * read or reconnect. See ContentType in protocol.ts for what the payloads hold. `home`: the Home hints the write may cause for
 * members outside the course socket (homeHints.ts); they ride on this same call, so they cost no request of their own here.
 */
export async function notifyContent(
  env: Env,
  courseId: string,
  type: ContentType,
  targets: ContentTarget[],
  home: HomeHintSpec[] = [],
): Promise<void> {
  try {
    unwrap(await liveStub(env, courseId).contentEvent({ courseId, type, targets, ...(home.length > 0 ? { home } : {}) }));
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'live.content_notify_failed', course_id: courseId, type, err: String(e) }));
  }
}

/** Who a `course.changed` hint is for: the staff sockets, the student sockets, both, or one person's own sockets. */
export type ChangedAudience = 'staff' | 'students' | 'both' | `user:${string}`;

/**
 * Tell the open sockets of a course that something in `scope` changed (docs/02-SDD.md 9.4.3): a hint with no content, so a screen
 * that shows it reads it once (the App spreads the reads over 0..2 s). One DO call, after the write committed, no DB read, never
 * fails the write. `id` names the row when one did, `rev` its revision; both are optional and only help a screen skip a read.
 * Hints of one scope inside LIVE_CHANGED_COALESCE_MS are merged by the DO. Put what a person must not see in the read, not here:
 * a hint says only that something changed.
 */
export async function notifyCourseChanged(
  env: Env,
  courseId: string,
  c: { scope: CourseChangedScope; audience: ChangedAudience; id?: string | undefined; rev?: number | undefined },
): Promise<void> {
  await notifyContent(env, courseId, 'course.changed', changedTargets(courseId, c));
}

/** The `course.changed` targets of one audience; also used to put a hint beside content in one call (see notifyContent). */
export function changedTargets(
  courseId: string,
  c: { scope: CourseChangedScope; audience: ChangedAudience; id?: string | undefined; rev?: number | undefined },
): ContentTarget[] {
  const data = {
    course_id: courseId,
    scope: c.scope,
    ...(c.id === undefined ? {} : { id: c.id }),
    ...(c.rev === undefined ? {} : { rev: c.rev }),
  };
  const to: ContentTarget['to'][] = c.audience === 'both' ? ['staff', 'students'] : [c.audience];
  return to.map((t) => ({ to: t, type: 'course.changed' as const, data }));
}

/** A Home hint spec with its title and author name cut to LIVE_HINT_TITLE_MAX; absent ones left out. */
export function homeSpec(s: Omit<HomeHintSpec, 'title' | 'by'> & { title?: string | null; by?: string | null }): HomeHintSpec {
  const { title, by, ...rest } = s;
  return { ...rest, ...(title ? { title: clip(title) } : {}), ...(by ? { by: clip(by) } : {}) };
}

/** Every member of the course; the payload is the same for both. */
export const toMembers = (data: Record<string, unknown>): ContentTarget[] => [
  { to: 'staff', data },
  { to: 'students', data },
];

/** `base` plus `extra` (the item itself), or `base` alone, a hint, when the whole is over LIVE_CONTENT_MAX_BYTES. */
export function sized(base: Record<string, unknown>, extra: Record<string, unknown>): Record<string, unknown> {
  const full = { ...base, ...extra };
  return JSON.stringify(full).length <= POLICY.LIVE_CONTENT_MAX_BYTES ? full : base;
}

export function announcementData(
  courseId: string,
  op: 'create' | 'update' | 'delete',
  a: { id: string; rev: number; updated_at: number; title?: string; by?: string | null; author_id?: string },
  item?: Record<string, unknown>,
): Record<string, unknown> {
  const base = {
    course_id: courseId,
    id: a.id,
    op,
    rev: a.rev,
    updated_at: a.updated_at,
    ...(a.title === undefined ? {} : { title: clip(a.title) }),
    ...(a.by ? { by: clip(a.by) } : {}),
    ...(a.author_id === undefined ? {} : { author_id: a.author_id }),
  };
  return item === undefined ? base : sized(base, { item });
}

export function discussionData(
  courseId: string,
  op: 'topic_create' | 'topic_update' | 'topic_delete' | 'reply_add' | 'reply_delete',
  d: { id: string; updated_at?: number; reply_id?: string; title?: string; by?: string | null; author_id?: string },
  extra?: Record<string, unknown>,
): Record<string, unknown> {
  const base = {
    course_id: courseId,
    id: d.id,
    op,
    updated_at: d.updated_at ?? now(),
    ...(d.reply_id === undefined ? {} : { reply_id: d.reply_id }),
    ...(d.title === undefined ? {} : { title: clip(d.title) }),
    ...(d.by ? { by: clip(d.by) } : {}),
    ...(d.author_id === undefined ? {} : { author_id: d.author_id }),
  };
  return extra === undefined ? base : sized(base, extra);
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

/**
 * Tell one person's Home socket that their friends list changed (a request arrived, was accepted or withdrawn; SDD 9.4.6): one
 * UserLive request, nothing when no Home is open. Best effort, never fails the write.
 */
export async function notifyFriendsChanged(env: Env, userId: string): Promise<void> {
  try {
    await env.UNICOU_USER_LIVE.get(env.UNICOU_USER_LIVE.idFromName(userLiveName(userId))).friendsChanged();
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'live.friends_notify_failed', err: String(e) }));
  }
}
