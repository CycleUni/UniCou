/**
 * UNICOU_PUSH_QUEUE producer and message contract (SDD §14.2, §14.3; C-FBK-01, D-18).
 *
 * Two message kinds on one queue:
 *  - `fanout` (one per event): the consumer resolves recipients — active students of a course visible to
 *    students, with a device token, whose push preference allows the event, minus users currently
 *    connected to the CourseLive DO for live events (activity open) — and enqueues …
 *  - `deliver` (up to PUSH_CHUNK recipients each, docs/runbook-push.md §7): sends to each recipient's device tokens,
 *    deleting tokens FCM reports as invalid. Chunks keep a big course inside the Queues free plan (10,000 operations a
 *    day, about 3 per message): 1,000 students are ~50 messages, not 1,000.
 * Messages carry ids and display titles only: never answers, scores or device tokens (SDD §14.2).
 * Producers are best-effort: a failed enqueue never fails the write that triggered it.
 * Attendance never sends push (D-18): students see an open sheet on Home (show_on_home) or inside the course.
 */
import { z } from 'zod';
import { traceField } from '../../lib/requestId';
import type { Env } from '../../env';
import { log } from '../../lib/log';
import { POLICY } from '../../lib/policy';
import { DAY, HOUR, MINUTE, now } from '../../lib/time';
import { parseNotifyPrefs, type NotifyPrefs } from '../accounts/users';
import type { PushContent, PushDelivery } from './fcm';

export const PUSH_EVENTS = ['announcement', 'activity'] as const;
export type PushEvent = (typeof PUSH_EVENTS)[number];

/**
 * Direct (no fanout) events, enqueued as `deliver` messages by their producer (SDD §22.23):
 *  - `alert`: the daily learning-alert run tells a course's staff how many students newly need attention (`count`);
 *  - `care`: a teacher's care message to one student. The body is the teacher's own words, never warning wording.
 *  - `makeup`: a student's make-up period of an exam has started (T-EXAM-14, Q9); only that student, per `exam_makeup`.
 *  - `teacher_application`: the result of the user's own teacher application (SDD §22.33) — account-level, so no
 *    course: `course_id` is absent and `status` says approved / rejected. The reason is never in the push.
 *  - `regrade`: a teacher's correction changed a student's score of a published exam (SDD §22.58); only those students,
 *    per `score_change`. Never the score.
 *  - `feedback`: a teacher reminds a student to read an assignment's feedback (SDD §22.61), per `score_change`.
 *  - `hwfiles`: staff are told that an assignment's submitted files will be removed soon (SDD §12.6); the title only.
 *  - `answerimages`: the same for the photo answers of an activity.
 *  - `study`: the daily study reminder (SDD §22.52) — account-level; `count` is the questions due, never a question.
 */
export const DELIVER_EVENTS = [
  ...PUSH_EVENTS,
  'alert',
  'care',
  'makeup',
  'teacher_application',
  'study',
  'regrade',
  'feedback',
  'hwfiles',
  'answerimages',
  // Notification center (migration 0011): a must-deliver inbox notification (services/notify/inbox.ts). The item
  // carries the inbox row's id and deep link; the title/body snapshots are the notification's own.
  'inbox',
] as const;
export type DeliverEvent = (typeof DELIVER_EVENTS)[number];

/** Live events skip users who are online in the course (they see it over the WebSocket; SDD §14.2). */
export const ONLINE_EXCLUDED: Record<PushEvent, boolean> = { announcement: false, activity: true };

export const fanoutMessage = z.object({
  v: z.literal(1),
  kind: z.literal('fanout'),
  traceId: z.string().max(64).optional(),
  event: z.enum(PUSH_EVENTS),
  course_id: z.string().min(1),
  ref_id: z.string().min(1),
  /** Activity run number: a reopened activity notifies again. */
  run: z.number().int().min(1).optional(),
  /** The actor (author) is never notified about their own event. */
  actor_id: z.string().min(1).optional(),
  /** When the event happened (epoch ms): the deliveries' TTL counts from here. */
  at: z.number().int().min(0),
});
export type FanoutMessage = z.infer<typeof fanoutMessage>;

/**
 * Delivery limits (docs/runbook-push.md §7). Kept here, not in POLICY, because they describe the queue contract:
 *  - PUSH_CHUNK recipients per `deliver` message;
 *  - PUSH_SENDS_PER_INVOCATION FCM requests per consumer run: the Workers free plan allows 50 outbound requests per
 *    invocation, and the OAuth refresh needs one. What does not fit goes on in a continuation message.
 *  - a retryable FCM answer is retried PUSH_MAX_ATTEMPTS times in all, after PUSH_BACKOFF_SECONDS, never past the event's TTL.
 */
export const PUSH_CHUNK = 20;
export const PUSH_SENDS_PER_INVOCATION = 40;
export const PUSH_MAX_ATTEMPTS = 5;
export const PUSH_BACKOFF_SECONDS = [30, 120, 600, 1800] as const;
/** Device tokens not registered again for this long are stale (FCM's guide: about a month; the app refreshes weekly). */
export const PUSH_TOKEN_STALE = 60 * DAY;

export function backoffSeconds(attempt: number): number {
  return PUSH_BACKOFF_SECONDS[Math.min(Math.max(attempt, 1), PUSH_BACKOFF_SECONDS.length) - 1] ?? 1800;
}

/** One recipient of a `deliver` message. */
export const deliverItem = z.object({
  /** Direct events: guards a producer that runs twice. Fanout chunks dedupe as a whole (`key`). */
  dedupe_key: z.string().min(1).max(300).optional(),
  event: z.enum(DELIVER_EVENTS),
  user_id: z.string().min(1),
  /** Absent only for account-level events (`teacher_application`, `study`). */
  course_id: z.string().min(1).optional(),
  ref_id: z.string().min(1),
  locale: z.enum(['zh-TW', 'en']),
  course_title: z.string(),
  ref_title: z.string(),
  /** `alert`: students newly alerted in the course. `study`: questions due for review. */
  count: z.number().int().min(0).optional(),
  /** `study` only: days until the exam named in `ref_title`, when one is being prepared for. */
  days_left: z.number().int().min(0).optional(),
  /** `teacher_application` only: the review result. */
  status: z.enum(['approved', 'rejected']).optional(),
  /** `inbox` only: the notifications row this push belongs to, its deep link and body snapshot. */
  notification_id: z.string().min(1).max(64).optional(),
  link: z.string().min(1).max(300).optional(),
  body_text: z.string().max(500).optional(),
  /** `inbox` only: the notification kind (announcement, grade_published, …), for the data payload. */
  inbox_kind: z.string().min(1).max(64).optional(),
  /** A retry or continuation: only these devices (first 16 hex of the token's SHA-256; never the token itself). */
  only: z
    .array(z.string().regex(/^[0-9a-f]{16}$/))
    .min(1)
    .max(POLICY.PUSH_TOKENS_PER_USER_MAX)
    .optional(),
});
export type DeliverItem = z.infer<typeof deliverItem>;

export const deliverMessage = z.object({
  v: z.literal(1),
  kind: z.literal('deliver'),
  /** Request id of the producer, for the logs only. */
  traceId: z.string().max(64).optional(),
  /** Dedupe of the whole message (fanout chunks, retries, continuations). */
  key: z.string().min(1).max(300).optional(),
  /** When the event happened (epoch ms): the TTL counts from here, across retries. */
  at: z.number().int().min(0),
  /** 1 = first try; a retry message carries the next number. */
  attempt: z.number().int().min(1).max(PUSH_MAX_ATTEMPTS),
  items: z.array(deliverItem).min(1).max(PUSH_CHUNK),
});
export type DeliverMessage = z.infer<typeof deliverMessage>;

/**
 * `live_end` (one per close of a question run): end the lock-screen "question open" on every device showing it
 * (services/notify/liveActivities.ts). Not deduped: ending twice is harmless, and the rows go after the first.
 */
export const liveEndMessage = z.object({
  v: z.literal(1),
  kind: z.literal('live_end'),
  traceId: z.string().max(64).optional(),
  course_id: z.string().min(1),
  activity_id: z.string().min(1),
  run: z.number().int().min(1),
  /** Set on a follow-up after a busy FCM (1 when absent). */
  attempt: z.number().int().min(1).max(PUSH_MAX_ATTEMPTS).optional(),
});
export type LiveEndMessage = z.infer<typeof liveEndMessage>;

export const pushMessage = z.discriminatedUnion('kind', [fanoutMessage, deliverMessage, liveEndMessage]);

export function eventKey(m: Pick<FanoutMessage, 'event' | 'ref_id' | 'run'>): string {
  return `push:${m.event}:${m.ref_id}${m.run !== undefined ? `:${m.run}` : ''}`;
}

/**
 * Push preference (S-AUTH-02): the user's `notify_prefs_json` as M5-B01 stores it — one switch per kind; anything
 * missing or unparsable means the default (parseNotifyPrefs). `alert` (staff) and `care` (one teacher, one student)
 * have no switch. The consumer checks again at send time, so a switch turned off after the event still counts.
 */
const PREF_OF_EVENT: Record<DeliverEvent, keyof NotifyPrefs | null> = {
  announcement: 'announcement',
  activity: 'activity_open',
  makeup: 'exam_makeup',
  teacher_application: 'teacher_application',
  study: 'study_reminder',
  regrade: 'score_change',
  feedback: 'score_change',
  hwfiles: null,
  answerimages: null,
  alert: null,
  care: null,
  // Inbox pushes are gated by user_notification_prefs.push_enabled instead (checked at enqueue and
  // again by the consumer), not by a per-kind switch.
  inbox: null,
};

export function pushAllowed(prefsJson: string | null | undefined, event: DeliverEvent): boolean {
  const key = PREF_OF_EVENT[event];
  return key === null || parseNotifyPrefs(prefsJson ?? null)[key];
}

/**
 * Per kind: how long a push stays worth showing, whether it should wake the phone, and its iOS interruption level
 * (docs/runbook-push.md §7). A question is answered in class, so it lives minutes and breaks through Focus; a review
 * reminder or the staff's morning summary can wait for the next time the phone is looked at.
 */
export const EVENT_DELIVERY: Record<DeliverEvent, { ttl: number; urgent: boolean; level: PushDelivery['level'] }> = {
  activity: { ttl: 15 * MINUTE, urgent: true, level: 'time-sensitive' },
  makeup: { ttl: 6 * HOUR, urgent: true, level: 'active' },
  announcement: { ttl: 3 * DAY, urgent: true, level: 'active' },
  care: { ttl: 3 * DAY, urgent: true, level: 'active' },
  regrade: { ttl: 3 * DAY, urgent: false, level: 'active' },
  feedback: { ttl: 3 * DAY, urgent: false, level: 'active' },
  hwfiles: { ttl: 7 * DAY, urgent: false, level: 'passive' },
  answerimages: { ttl: 7 * DAY, urgent: false, level: 'passive' },
  teacher_application: { ttl: 7 * DAY, urgent: false, level: 'active' },
  alert: { ttl: 1 * DAY, urgent: false, level: 'passive' },
  study: { ttl: 12 * HOUR, urgent: false, level: 'passive' },
  inbox: { ttl: 3 * DAY, urgent: true, level: 'active' },
};

export function pushDelivery(item: DeliverItem, at: number): PushDelivery {
  const p = EVENT_DELIVERY[item.event];
  return {
    expiresAt: at + p.ttl,
    urgent: p.urgent,
    level: p.level,
    threadId: item.course_id ?? item.event,
    label: `unicou-${item.event}`,
  };
}

/** Deep-link route inside the App (go_router paths, SDD §16.4). */
export function pushRoute(event: DeliverEvent, courseId: string, refId = ''): string {
  switch (event) {
    case 'teacher_application':
      return '/me';
    case 'study':
      return '/study';
    case 'announcement':
      return `/courses/${courseId}/announcements`;
    case 'activity':
      return `/courses/${courseId}/live`;
    case 'alert':
      return `/courses/${courseId}/stats/alerts`;
    case 'care':
      return `/courses/${courseId}`;
    case 'feedback':
    case 'hwfiles':
      return `/courses/${courseId}/assignments/${refId}`;
    case 'answerimages':
      return `/courses/${courseId}/activities/${refId}`;
    case 'makeup':
    case 'regrade':
      // A make-up or a correction is always an exam: straight to its own page.
      return `/courses/${courseId}/exam/${refId}`;
    case 'inbox':
      // The item's own `link` is the route (pushContent); this is only the fallback.
      return '/notifications';
  }
}

const PREFIX: Record<DeliverEvent, Record<'zh-TW' | 'en', string>> = {
  announcement: { 'zh-TW': '新公告：', en: 'New announcement: ' },
  activity: { 'zh-TW': '題目開放作答：', en: 'Question open: ' },
  alert: { 'zh-TW': '學習預警：', en: 'Learning alerts: ' },
  care: { 'zh-TW': '教師關懷訊息：', en: 'A note from your teacher: ' },
  makeup: { 'zh-TW': '補考開始：', en: 'Make-up exam open: ' },
  teacher_application: { 'zh-TW': '', en: '' },
  study: { 'zh-TW': '今日複習：', en: 'Today’s review: ' },
  regrade: { 'zh-TW': '成績更正：', en: 'Score corrected: ' },
  feedback: { 'zh-TW': '作業回饋待查看：', en: 'Feedback to read: ' },
  hwfiles: { 'zh-TW': '繳交檔案即將到期：', en: 'Submitted files expire soon: ' },
  answerimages: { 'zh-TW': '作答圖片即將到期：', en: 'Photo answers expire soon: ' },
  inbox: { 'zh-TW': '', en: '' },
};

const TEACHER_APPLICATION_TEXT = {
  approved: {
    'zh-TW': '你的教師帳號申請已通過，現在可以建立課程了',
    en: 'Your teacher account request was approved: you can now create courses',
  },
  rejected: {
    'zh-TW': '你的教師帳號申請未通過，請到「帳號」查看原因',
    en: 'Your teacher account request was not approved: see Account for the reason',
  },
} as const;

function studyText(m: DeliverItem): string {
  const n = m.count ?? 0;
  const en = m.locale === 'en';
  const parts: string[] = [];
  if (m.days_left !== undefined)
    parts.push(en ? `“${m.ref_title}” in ${m.days_left} day${m.days_left === 1 ? '' : 's'}` : `「${m.ref_title}」剩餘 ${m.days_left} 天`);
  if (n > 0) parts.push(en ? `${n} question${n === 1 ? '' : 's'} to go over again` : `有 ${n} 題錯題待複習`);
  return `${PREFIX.study[m.locale]}${parts.join(en ? '; ' : '，')}`;
}

function bodyText(m: DeliverItem): string {
  if (m.event === 'teacher_application') return TEACHER_APPLICATION_TEXT[m.status ?? 'approved'][m.locale];
  if (m.event === 'study') return studyText(m);
  if (m.event !== 'alert') return `${PREFIX[m.event][m.locale]}${m.ref_title}`;
  const n = m.count ?? 0;
  return m.locale === 'en'
    ? `${PREFIX.alert.en}${n} student${n === 1 ? '' : 's'} may need support`
    : `${PREFIX.alert['zh-TW']}${n} 位學生需要關懷`;
}

const clip = (s: string, n: number) => (s.length > n ? `${s.slice(0, n - 1)}…` : s);

/** Notification text + data payload. Course name and title only (SDD §14.2). */
export function pushContent(m: DeliverItem): PushContent {
  if (m.event === 'inbox')
    return {
      title: clip(m.course_title || 'UniCou', 80),
      body: clip(m.body_text ? `${m.ref_title}${m.locale === 'en' ? ': ' : '：'}${m.body_text}` : m.ref_title, 150),
      data: {
        v: '1',
        type: m.event,
        kind: m.inbox_kind ?? '',
        notification_id: m.notification_id ?? '',
        ...(m.course_id === undefined ? {} : { course_id: m.course_id }),
        ref_id: m.ref_id,
        route: m.link ?? pushRoute(m.event, m.course_id ?? '', m.ref_id),
      },
      collapseKey: `inbox:${m.notification_id ?? m.ref_id}`,
    };
  if (m.event === 'study')
    return {
      title: 'UniCou',
      body: clip(bodyText(m), 150),
      data: { v: '1', type: m.event, route: pushRoute(m.event, '') },
      // One a day: a newer one replaces an unread older one.
      collapseKey: m.event,
    };
  if (m.event === 'teacher_application' || m.course_id === undefined)
    return {
      title: 'UniCou',
      body: clip(bodyText(m), 150),
      data: { v: '1', type: m.event, application_id: m.ref_id, status: m.status ?? '', route: pushRoute(m.event, '') },
      collapseKey: `${m.event}:${m.ref_id}`,
    };
  const idKey = {
    announcement: 'announcement_id',
    activity: 'activity_id',
    alert: 'course_ref',
    care: 'care_id',
    makeup: 'activity_id',
    regrade: 'activity_id',
    feedback: 'assignment_id',
    hwfiles: 'assignment_id',
    answerimages: 'activity_id',
    teacher_application: 'application_id',
    inbox: 'notification_id',
  }[m.event];
  return {
    title: clip(m.course_title, 80),
    body: clip(bodyText(m), 150),
    data: { v: '1', type: m.event, course_id: m.course_id, [idKey]: m.ref_id, route: pushRoute(m.event, m.course_id, m.ref_id) },
    collapseKey: `${m.event}:${m.ref_id}`,
  };
}

/** Queue messages per sendBatch: at most 100, and well under its 256 KB total. */
const SEND_BATCH_MAX = 100;
const SEND_BATCH_BYTES = 200_000;

/** Sends `bodies` in as few sendBatch calls as the limits allow. Throws on a failed call (the caller decides). */
export async function sendPushMessages(queue: Queue, bodies: readonly (DeliverMessage | FanoutMessage)[], delaySeconds = 0): Promise<void> {
  let batch: { body: DeliverMessage | FanoutMessage; contentType: 'json'; delaySeconds?: number }[] = [];
  let bytes = 0;
  for (const body of bodies) {
    const size = JSON.stringify(body).length + 100;
    if (batch.length > 0 && (batch.length >= SEND_BATCH_MAX || bytes + size > SEND_BATCH_BYTES)) {
      await queue.sendBatch(batch);
      batch = [];
      bytes = 0;
    }
    batch.push({ body: { ...traceField(), ...body }, contentType: 'json', ...(delaySeconds > 0 ? { delaySeconds } : {}) });
    bytes += size;
  }
  if (batch.length > 0) await queue.sendBatch(batch);
}

/** `items` as `deliver` messages of PUSH_CHUNK recipients; `keyOf(i)` names chunk i when the chunks dedupe as a whole. */
export function deliverChunks(
  items: readonly DeliverItem[],
  opts: { at: number; attempt?: number; keyOf?: (i: number) => string },
): DeliverMessage[] {
  const out: DeliverMessage[] = [];
  for (let i = 0; i < items.length; i += PUSH_CHUNK) {
    const key = opts.keyOf?.(out.length);
    out.push({
      v: 1,
      kind: 'deliver',
      ...(key === undefined ? {} : { key }),
      at: opts.at,
      attempt: opts.attempt ?? 1,
      items: items.slice(i, i + PUSH_CHUNK),
    });
  }
  return out;
}

/**
 * Best-effort direct deliveries (`alert`, `care`, `makeup`, `regrade`, `study`, `teacher_application`); skipped when
 * push is not configured. Every item needs its own `dedupe_key`. Returns whether it enqueued.
 */
export async function enqueueDeliveries(env: Env, items: readonly (DeliverItem & { dedupe_key: string })[]): Promise<boolean> {
  if (!env.FCM_SERVICE_ACCOUNT || items.length === 0) return false;
  try {
    await sendPushMessages(env.UNICOU_PUSH_QUEUE, deliverChunks(items, { at: now() }));
    return true;
  } catch (e) {
    log('warn', { msg: 'push.enqueue_failed', event: items[0]?.event, err: e instanceof Error ? e.name : 'unknown' });
    return false;
  }
}

/** Best-effort trigger (D-18). Skipped entirely when push is not configured (no service account). */
export async function enqueuePush(env: Env, m: Omit<FanoutMessage, 'v' | 'kind' | 'at'>): Promise<void> {
  if (!env.FCM_SERVICE_ACCOUNT) return;
  try {
    await env.UNICOU_PUSH_QUEUE.send({ v: 1, kind: 'fanout', at: now(), ...traceField(), ...m } satisfies FanoutMessage, {
      contentType: 'json',
    });
  } catch (e) {
    log('warn', { msg: 'push.enqueue_failed', event: m.event, course_id: m.course_id, err: e instanceof Error ? e.name : 'unknown' });
  }
}
