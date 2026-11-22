/**
 * PUSH_QUEUE producer and message contract (SDD §14.2, §14.3; C-FBK-01, D-18).
 *
 * Two message kinds on one queue:
 *  - `fanout` (one per event): the consumer resolves recipients — active students of a course visible to
 *    students, with a device token, whose push preference allows the event, minus users currently
 *    connected to the CourseLive DO for live events (activity / attendance open) — and enqueues …
 *  - `deliver` (one per recipient, dedupe key `push:<event>:<ref>[:<run>]:<uid>`): sends to each of
 *    the user's device tokens, deleting tokens FCM reports as invalid.
 * Messages carry ids and display titles only: never answers, scores or device tokens (SDD §14.2).
 * Producers are best-effort: a failed enqueue never fails the write that triggered it.
 */
import { z } from 'zod';
import type { Env } from '../../env';
import { log } from '../../lib/log';

export const PUSH_EVENTS = ['announcement', 'attendance', 'activity'] as const;
export type PushEvent = (typeof PUSH_EVENTS)[number];

/** Live events skip users who are online in the course (they see it over the WebSocket; SDD §14.2). */
export const ONLINE_EXCLUDED: Record<PushEvent, boolean> = { announcement: false, attendance: true, activity: true };

export const fanoutMessage = z.object({
  v: z.literal(1),
  kind: z.literal('fanout'),
  event: z.enum(PUSH_EVENTS),
  course_id: z.string().min(1),
  ref_id: z.string().min(1),
  /** Activity run number: a reopened activity notifies again. */
  run: z.number().int().min(1).optional(),
  /** The actor (author) is never notified about their own event. */
  actor_id: z.string().min(1).optional(),
});
export type FanoutMessage = z.infer<typeof fanoutMessage>;

export const deliverMessage = z.object({
  v: z.literal(1),
  kind: z.literal('deliver'),
  dedupe_key: z.string().min(1).max(300),
  event: z.enum(PUSH_EVENTS),
  user_id: z.string().min(1),
  course_id: z.string().min(1),
  ref_id: z.string().min(1),
  locale: z.enum(['zh-TW', 'en']),
  course_title: z.string(),
  ref_title: z.string(),
});
export type DeliverMessage = z.infer<typeof deliverMessage>;

export const pushMessage = z.discriminatedUnion('kind', [fanoutMessage, deliverMessage]);

export function eventKey(m: Pick<FanoutMessage, 'event' | 'ref_id' | 'run'>): string {
  return `push:${m.event}:${m.ref_id}${m.run !== undefined ? `:${m.run}` : ''}`;
}

/**
 * Push preference (S-AUTH-02, `users.notify_prefs_json`). The single place that decides whether a user
 * wants a push for an event; anything missing or unparsable means "enabled". Understood shapes:
 *   {"push": false}                                  — all push off
 *   {"push": {"enabled": false}}                     — all push off
 *   {"push": {"announcement": false, ...}}           — per event
 *   {"announcement": false, ...}                     — per event (flat)
 */
export function pushAllowed(prefsJson: string | null | undefined, event: PushEvent): boolean {
  if (prefsJson === null || prefsJson === undefined || prefsJson === '') return true;
  let prefs: unknown;
  try {
    prefs = JSON.parse(prefsJson);
  } catch {
    return true;
  }
  if (typeof prefs !== 'object' || prefs === null) return true;
  const p = prefs as Record<string, unknown>;
  if (p.push === false) return false;
  if (typeof p.push === 'object' && p.push !== null) {
    const push = p.push as Record<string, unknown>;
    if (push.enabled === false || push[event] === false) return false;
  }
  return p[event] !== false;
}

/** Deep-link route inside the App (go_router paths, SDD §16.4). */
export function pushRoute(event: PushEvent, courseId: string): string {
  return event === 'announcement' ? `/courses/${courseId}/announcements` : `/courses/${courseId}/live`;
}

const PREFIX: Record<PushEvent, Record<'zh-TW' | 'en', string>> = {
  announcement: { 'zh-TW': '新公告：', en: 'New announcement: ' },
  attendance: { 'zh-TW': '點名開始：', en: 'Attendance open: ' },
  activity: { 'zh-TW': '題目開放作答：', en: 'Question open: ' },
};

const clip = (s: string, n: number) => (s.length > n ? `${s.slice(0, n - 1)}…` : s);

/** Notification text + data payload. Course name and title only (SDD §14.2). */
export function pushContent(m: DeliverMessage) {
  const idKey = m.event === 'announcement' ? 'announcement_id' : m.event === 'attendance' ? 'attendance_id' : 'activity_id';
  return {
    title: clip(m.course_title, 80),
    body: clip(`${PREFIX[m.event][m.locale]}${m.ref_title}`, 150),
    data: { v: '1', type: m.event, course_id: m.course_id, [idKey]: m.ref_id, route: pushRoute(m.event, m.course_id) },
    collapseKey: `${m.event}:${m.ref_id}`,
  };
}

/** Best-effort trigger (D-18). Skipped entirely when push is not configured (no service account). */
export async function enqueuePush(env: Env, m: Omit<FanoutMessage, 'v' | 'kind'>): Promise<void> {
  if (!env.FCM_SERVICE_ACCOUNT) return;
  try {
    await env.PUSH_QUEUE.send({ v: 1, kind: 'fanout', ...m } satisfies FanoutMessage, { contentType: 'json' });
  } catch (e) {
    log('warn', { msg: 'push.enqueue_failed', event: m.event, course_id: m.course_id, err: e instanceof Error ? e.name : 'unknown' });
  }
}
