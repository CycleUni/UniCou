/** CourseLive wire protocol and RPC types (SDD §9.4, §10.2). */
import { log } from '../../lib/log';
import type { UiLocale } from '../../lib/localeText';

export const SUBPROTOCOL = 'unicou.v1';

export const CLOSE = {
  NORMAL: 1000,
  EXPIRED: 4001,
  FORBIDDEN: 4003,
  RATE: 4008,
  REPLACED: 4009,
  COURSE_ENDED: 4010,
  /** The object could not answer a hello: the client redials with its usual wait. */
  FAILED: 1011,
} as const;

/**
 * Make room for one more socket of a person: close their oldest open ones (4009 replaced, which the app does not
 * redial) so at most `max - 1` stay open. `sockets` are that person's sockets on this DO. `connectedAt` reads
 * each socket's attachment (readAttachment), which closes a socket whose attachment is unusable, so it is
 * evaluated once per socket up front: inside a sort comparator it would run an implementation-defined number
 * of times — never for a single socket, repeatedly for many — and a bad attachment could survive the connect
 * that was supposed to clear it.
 */
export function makeRoomForSocket(sockets: WebSocket[], connectedAt: (ws: WebSocket) => number, max: number): void {
  const open = sockets
    .filter((ws) => ws.readyState === WebSocket.OPEN)
    .map((ws) => ({ ws, at: connectedAt(ws) }))
    // A socket with no usable attachment reports -Infinity and is already closed by the read above: it
    // holds no slot, so it neither counts toward the cap nor gets a second, replaced close.
    .filter(({ at }) => Number.isFinite(at))
    .sort((a, b) => a.at - b.at)
    .map(({ ws }) => ws);
  for (const ws of open.slice(0, Math.max(0, open.length - max + 1))) {
    try {
      ws.close(CLOSE.REPLACED, 'replaced');
    } catch {
      // already closing
    }
  }
}

/**
 * Read a hibernated socket's attachment through the owning object's `parse`, which returns null when a field the
 * object cannot safely default is missing or mistyped (an attachment serialized by older code, or none at all).
 * A bad attachment never throws into the caller — one stale socket must not break a broadcast to the rest — so it
 * is logged (no ids, no payload) and the socket is closed as expired: the client redials at once and the fresh
 * socket carries a current attachment. Fields an older version simply did not have are `parse`'s to default.
 */
export function readAttachment<T>(ws: WebSocket, parse: (raw: Record<string, unknown>) => T | null): T | null {
  let raw: unknown;
  try {
    raw = ws.deserializeAttachment();
  } catch {
    raw = null;
  }
  const att = typeof raw === 'object' && raw !== null && !Array.isArray(raw) ? parse(raw as Record<string, unknown>) : null;
  if (att !== null) return att;
  log('warn', { msg: 'live.bad_attachment' });
  try {
    ws.close(CLOSE.EXPIRED, 'expired');
  } catch {
    // already closing
  }
  return null;
}

/** A finite number field of a raw attachment, or null when it is missing or mistyped. */
export const attNumber = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : null);

export type CourseRole = 'owner' | 'ta' | 'student';

/** Built by the Worker after authentication; the DO never trusts client-supplied identity. */
export interface Actor {
  userId: string;
  courseRole: CourseRole;
  displayName: string;
  /**
   * The viewer's stored locale (users.locale), for server-rendered neutral titles. Set by the Worker from the
   * account read it already does at dial time; omitted by callers with no viewer (guests, internal RPC), which
   * the DO renders as zh-TW. Never taken from the client, so an old app version needs no change.
   */
  locale?: UiLocale;
}

export const isStaffRole = (r: CourseRole) => r === 'owner' || r === 'ta';

export type Audience = 'all' | 'staff' | 'students' | 'projector' | `user:${string}`;

export type CloseReason = 'manual' | 'timer' | 'hard_cap' | 'course_deleted';

/** RPC results never throw domain errors across the RPC boundary; the Worker maps `code` to AppError. */
export type RpcResult<T> = { ok: true; value: T } | { ok: false; code: string; extra?: Record<string, unknown> };

export const ok = <T>(value: T): RpcResult<T> => ({ ok: true, value });
export const fail = <T = never>(code: string, extra?: Record<string, unknown>): RpcResult<T> =>
  extra ? { ok: false, code, extra } : { ok: false, code };

/**
 * JSON for an internal header: non-ASCII (a Chinese display name) as \uXXXX escapes, so the header stays
 * ASCII as the Fetch spec requires; JSON.parse on the other side restores it unchanged.
 */
export const headerJson = (v: unknown): string =>
  JSON.stringify(v).replace(/[\u007f-\uffff]/g, (ch) => `\\u${ch.charCodeAt(0).toString(16).padStart(4, '0')}`);

/**
 * Content events (announcements, discussions, direct messages). Unlike the live-class events they are NOT stored in the
 * replay buffer and carry `seq: 0`. The payload is built by the Worker from the same DTOs as the REST endpoints, minus the
 * per-viewer fields (read state, `mine`), so a connected client folds it into the model it already has and reads nothing.
 * Over POLICY.LIVE_CONTENT_MAX_BYTES, or when the DTO could not be built, `item`/`replies` are left out (a hint: the
 * client reads the item when it is on screen). Nothing replays after a reconnect; the client re-reads the lists it has
 * open. An App that does not know a type ignores it.
 *
 *  - `announcement.changed` {course_id, id, op: create|update|delete, rev, updated_at, title?, by?, item?}
 *  - `discussion.changed`   {course_id, id (topic), op: topic_create|topic_update|topic_delete|reply_add|reply_delete,
 *                            updated_at, title?, by?, item? (topic), replies? (reply_add: oldest first), reply_id?}
 *  - `message.changed`      {course_id, id, student_id, op: send, updated_at, item?, student? (staff only)}
 *  - `message.open`         {course_id, open, updated_at}
 *  - `assignment.changed`   {course_id, id, op: create|due|update|delete, rev, title?, due_at?, updated_at, item?}  (item: the row as
 *                            the REST list returns it for that audience, minus the viewer's own fields: my_submission,
 *                            feedback_first, files_expire*; staff get stored_status, students never see a draft)
 *  - `submission.changed`   {course_id, id (assignment), op: submit|grade, updated_at, rows?}  (staff only: one row per student,
 *                            as the submissions list returns it minus file names; submits of one assignment are batched)
 *  - `course.changed`       {course_id, scope, id?, rev?}  a hint with no content: "something in this scope changed, read it
 *                            if you show it" (docs/02-SDD.md 9.4.3). `scope` is one of COURSE_CHANGED_SCOPES.
 *  - `grade.changed`        {course_id, id (activity), op: grade, updated_at, author_id, rows}  (staff only: one row per graded
 *                            response, as GET /activities/{aid}/responses has the grade fields; docs/02-SDD.md 9.4.5)
 */
export type ContentType =
  | 'announcement.changed'
  | 'discussion.changed'
  | 'message.changed'
  | 'message.open'
  | 'assignment.changed'
  | 'submission.changed'
  | 'course.changed'
  | 'grade.changed';

/**
 * What a `course.changed` hint is about. The one list of scopes: the App has its own copy (courseChangedScopes in
 * app/lib/core/realtime/live/changed.dart; a test keeps the two equal) and ignores a scope it does not know. To add one:
 * append it here and there, then call `notifyCourseChanged` after the write and `listenCourseChanged` on the screen.
 */
export const COURSE_CHANGED_SCOPES = [
  'assignments',
  'submissions',
  'feedback_first',
  'roster',
  'groups',
  'grades',
  'exams',
  'exam_grading',
  'attendance',
  'activities',
  'exports',
  'settings',
  // Batch D: slides, alerts and early warning, the stats tab.
  'slides',
  'alerts',
  'stats',
  // An exam's page limits lifted: for the student who hears it, or the cover for all.
  'exam_limits',
] as const;
export type CourseChangedScope = (typeof COURSE_CHANGED_SCOPES)[number];

/** Who hears it: every staff socket, every student socket, or one person's own sockets (`user:<id>`). */
export type HintAudience = 'staff' | 'students' | `user:${string}`;

/** One audience and the payload it gets (the payload may differ per audience: a student number is for staff only). */
export interface ContentTarget {
  to: HintAudience;
  data: Record<string, unknown>;
  /** Overrides the call's type for this audience (a write whose staff get the content and whose students get a hint). */
  type?: ContentType;
}
