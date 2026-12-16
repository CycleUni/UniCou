/**
 * UNICOU_PUSH_QUEUE producer and message contract (SDD §14.2, §14.3; C-FBK-01, D-18).
 *
 * Two message kinds on one queue:
 *  - `fanout` (one per event): the consumer resolves recipients — active students of a course visible to
 *    students, with a device token, whose push preference allows the event, minus users currently
 *    connected to the CourseLive DO for live events (activity open) — and enqueues …
 *  - `deliver` (one per recipient, dedupe key `push:<event>:<ref>[:<run>]:<uid>`): sends to each of
 *    the user's device tokens, deleting tokens FCM reports as invalid.
 * Messages carry ids and display titles only: never answers, scores or device tokens (SDD §14.2).
 * Producers are best-effort: a failed enqueue never fails the write that triggered it.
 * Attendance never sends push (D-18): students see an open sheet on Home (show_on_home) or inside the course.
 */
import { z } from 'zod';
import type { Env } from '../../env';
import { log } from '../../lib/log';
import { parseNotifyPrefs } from '../accounts/users';
import type { PushContent } from './fcm';

export const PUSH_EVENTS = ['announcement', 'activity'] as const;
export type PushEvent = (typeof PUSH_EVENTS)[number];

/**
 * Direct (no fanout) events, enqueued as `deliver` messages by their producer (SDD §22.23):
 *  - `alert`: the daily learning-alert run tells a course's staff how many students newly need attention (`count`);
 *  - `care`: a teacher's care message to one student. The body is the teacher's own words, never the word 預警.
 *  - `makeup`: a student's make-up period of an exam has started (T-EXAM-14, Q9); only that student, per `exam_makeup`.
 *  - `teacher_application`: the result of the user's own teacher application (SDD §22.33) — account-level, so no
 *    course: `course_id` is absent and `status` says approved / rejected. The reason is never in the push.
 *  - `regrade`: a teacher's correction changed a student's score of a published exam (SDD §22.58); only those students,
 *    per `score_change`. Never the score.
 *  - `feedback`: a teacher reminds a student to read an assignment's feedback (SDD §22.61), per `score_change`.
 *  - `study`: the daily study reminder (SDD §22.52) — account-level; `count` is the questions due, never a question.
 */
export const DELIVER_EVENTS = [...PUSH_EVENTS, 'alert', 'care', 'makeup', 'teacher_application', 'study', 'regrade', 'feedback'] as const;
export type DeliverEvent = (typeof DELIVER_EVENTS)[number];

/** Live events skip users who are online in the course (they see it over the WebSocket; SDD §14.2). */
export const ONLINE_EXCLUDED: Record<PushEvent, boolean> = { announcement: false, activity: true };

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
});
export type DeliverMessage = z.infer<typeof deliverMessage>;

/**
 * `live_end` (one per close of a question run): end the lock-screen "question open" on every device showing it
 * (services/notify/liveActivities.ts). Not deduped: ending twice is harmless, and the rows go after the first.
 */
export const liveEndMessage = z.object({
  v: z.literal(1),
  kind: z.literal('live_end'),
  course_id: z.string().min(1),
  activity_id: z.string().min(1),
  run: z.number().int().min(1),
});
export type LiveEndMessage = z.infer<typeof liveEndMessage>;

export const pushMessage = z.discriminatedUnion('kind', [fanoutMessage, deliverMessage, liveEndMessage]);

export function eventKey(m: Pick<FanoutMessage, 'event' | 'ref_id' | 'run'>): string {
  return `push:${m.event}:${m.ref_id}${m.run !== undefined ? `:${m.run}` : ''}`;
}

/**
 * Push preference (S-AUTH-02): the user's `notify_prefs_json` as M5-B01 stores it — one switch per trigger
 * (`announcement`, `activity_open`); anything missing or unparsable means "enabled".
 */
const PREF_OF_EVENT = { announcement: 'announcement', activity: 'activity_open' } as const;

export function pushAllowed(prefsJson: string | null | undefined, event: PushEvent): boolean {
  return parseNotifyPrefs(prefsJson ?? null)[PREF_OF_EVENT[event]];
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
      return `/courses/${courseId}/assignments/${refId}`;
    case 'makeup':
    case 'regrade':
      // A make-up or a correction is always an exam: straight to its own page.
      return `/courses/${courseId}/exam/${refId}`;
  }
}

const PREFIX: Record<DeliverEvent, Record<'zh-TW' | 'en', string>> = {
  announcement: { 'zh-TW': '新公告：', en: 'New announcement: ' },
  activity: { 'zh-TW': '題目開放作答：', en: 'Question open: ' },
  alert: { 'zh-TW': '學習預警：', en: 'Learning alerts: ' },
  care: { 'zh-TW': '老師的關心：', en: 'A note from your teacher: ' },
  makeup: { 'zh-TW': '補考開始：', en: 'Make-up exam open: ' },
  teacher_application: { 'zh-TW': '', en: '' },
  study: { 'zh-TW': '今日複習：', en: 'Today’s review: ' },
  regrade: { 'zh-TW': '成績更正：', en: 'Score corrected: ' },
  feedback: { 'zh-TW': '作業回饋等你看：', en: 'Feedback to read: ' },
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

function studyText(m: DeliverMessage): string {
  const n = m.count ?? 0;
  const en = m.locale === 'en';
  const parts: string[] = [];
  if (m.days_left !== undefined)
    parts.push(en ? `“${m.ref_title}” in ${m.days_left} day${m.days_left === 1 ? '' : 's'}` : `「${m.ref_title}」還有 ${m.days_left} 天`);
  if (n > 0) parts.push(en ? `${n} question${n === 1 ? '' : 's'} to go over again` : `有 ${n} 題錯題到期了`);
  return `${PREFIX.study[m.locale]}${parts.join(en ? '; ' : '，')}`;
}

function bodyText(m: DeliverMessage): string {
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
export function pushContent(m: DeliverMessage): PushContent {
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
    teacher_application: 'application_id',
  }[m.event];
  return {
    title: clip(m.course_title, 80),
    body: clip(bodyText(m), 150),
    data: { v: '1', type: m.event, course_id: m.course_id, [idKey]: m.ref_id, route: pushRoute(m.event, m.course_id, m.ref_id) },
    collapseKey: `${m.event}:${m.ref_id}`,
  };
}

/** Best-effort direct deliveries (`alert`, `care`); skipped when push is not configured. Returns whether it enqueued. */
export async function enqueueDeliveries(env: Env, messages: readonly Omit<DeliverMessage, 'v' | 'kind'>[]): Promise<boolean> {
  if (!env.FCM_SERVICE_ACCOUNT || messages.length === 0) return false;
  try {
    for (let i = 0; i < messages.length; i += 100)
      await env.UNICOU_PUSH_QUEUE.sendBatch(
        messages
          .slice(i, i + 100)
          .map((m) => ({ body: { v: 1, kind: 'deliver', ...m } satisfies DeliverMessage, contentType: 'json' as const })),
      );
    return true;
  } catch (e) {
    log('warn', { msg: 'push.enqueue_failed', event: messages[0]?.event, err: e instanceof Error ? e.name : 'unknown' });
    return false;
  }
}

/** Best-effort trigger (D-18). Skipped entirely when push is not configured (no service account). */
export async function enqueuePush(env: Env, m: Omit<FanoutMessage, 'v' | 'kind'>): Promise<void> {
  if (!env.FCM_SERVICE_ACCOUNT) return;
  try {
    await env.UNICOU_PUSH_QUEUE.send({ v: 1, kind: 'fanout', ...m } satisfies FanoutMessage, { contentType: 'json' });
  } catch (e) {
    log('warn', { msg: 'push.enqueue_failed', event: m.event, course_id: m.course_id, err: e instanceof Error ? e.name : 'unknown' });
  }
}
