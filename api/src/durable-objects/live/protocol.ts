/** CourseLive wire protocol and RPC types (SDD §9.4, §10.2). */

export const SUBPROTOCOL = 'unicou.v1';

export const CLOSE = {
  NORMAL: 1000,
  EXPIRED: 4001,
  FORBIDDEN: 4003,
  RATE: 4008,
  REPLACED: 4009,
  COURSE_ENDED: 4010,
} as const;

/**
 * Make room for one more socket of a person: close their oldest open ones (4009 replaced, which the app does not
 * redial) so at most `max - 1` stay open. `sockets` are that person's sockets on this DO.
 */
export function makeRoomForSocket(sockets: WebSocket[], connectedAt: (ws: WebSocket) => number, max: number): void {
  const open = sockets.filter((ws) => ws.readyState === WebSocket.OPEN).sort((a, b) => connectedAt(a) - connectedAt(b));
  for (const ws of open.slice(0, Math.max(0, open.length - max + 1))) ws.close(CLOSE.REPLACED, 'replaced');
}

export type CourseRole = 'owner' | 'ta' | 'student';

/** Built by the Worker after authentication; the DO never trusts client-supplied identity. */
export interface Actor {
  userId: string;
  courseRole: CourseRole;
  displayName: string;
}

export const isStaffRole = (r: CourseRole) => r === 'owner' || r === 'ta';

export type Audience = 'all' | 'staff' | 'students' | 'projector' | `user:${string}`;

export interface Envelope {
  v: 1;
  type: string;
  seq: number;
  ts: number;
  data: unknown;
}

export type CloseReason = 'manual' | 'timer' | 'hard_cap' | 'course_deleted';

/** RPC results never throw domain errors across the RPC boundary; the Worker maps `code` to AppError. */
export type RpcResult<T> = { ok: true; value: T } | { ok: false; code: string; extra?: Record<string, unknown> };

export const ok = <T>(value: T): RpcResult<T> => ({ ok: true, value });
export const fail = <T = never>(code: string, extra?: Record<string, unknown>): RpcResult<T> =>
  extra ? { ok: false, code, extra } : { ok: false, code };

/**
 * JSON for an internal header: non-ASCII (a display name such as 王老師) as \uXXXX escapes, so the header stays
 * ASCII as the Fetch spec requires; JSON.parse on the other side restores it unchanged.
 */
export const headerJson = (v: unknown): string =>
  JSON.stringify(v).replace(/[\u007f-\uffff]/g, (ch) => `\\u${ch.charCodeAt(0).toString(16).padStart(4, '0')}`);
