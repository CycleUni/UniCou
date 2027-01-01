/**
 * Exam proctoring events (T-EXAM-09, S-EXAM-03; D-07; SDD §22.28). Sent by the student's App, never typed by
 * a person, so one validation key covers every shape problem. Client times are the device's clock and only
 * kept for reference; the server stamps its own receive time.
 */
import * as z from 'zod';
import { MONITOR_SIGNAL_ACTIONS, MONITOR_SIGNAL_KINDS } from '../db/schema';
import { POLICY } from '../lib/policy';

const V = 'monitor.validation.events';
export const MONITOR_OS = ['windows', 'macos', 'linux', 'chromeos', 'ios', 'android', 'other'] as const;
export const MONITOR_BROWSERS = ['chrome', 'edge', 'firefox', 'safari', 'opera', 'samsung', 'other'] as const;
const clientId = z.string(V).min(1, V).max(64, V);
const ms = z.number(V).int(V).min(0, V).max(8_640_000_000_000, V);

/** The paper is on screen on this device (sent when the paper opens; a second device → multi_device). */
const openEvent = z.strictObject({ id: clientId, kind: z.literal('open'), at: ms });
/** The monitor is running: about once a minute while the paper can be answered. No event; it moves exam_monitor_beats. */
const beatEvent = z.strictObject({ id: clientId, kind: z.literal('beat'), at: ms });
/** The paper has just left the screen: kept as an open leave until its `leave` (same device, `at` = `left_at`) closes it. */
const awayEvent = z.strictObject({ id: clientId, kind: z.literal('away'), at: ms });
/** Happened after the hand-in, while the paper can still be revised; honoured only if the paper is handed in. */
const afterSubmit = z.literal(true, V).optional();
/**
 * Per-question activity: the device's totals so far for the questions it has touched (services/exams/itemActivity.ts).
 */
const itemsEvent = z.strictObject({
  id: clientId,
  kind: z.literal('items'),
  at: ms,
  items: z
    .array(
      z.strictObject({
        item_id: clientId,
        ms: z.number(V).int(V).min(0, V).max(86_400_000, V),
        changes: z.number(V).int(V).min(0, V).max(100_000, V),
      }),
      V,
    )
    .min(1, V)
    .max(POLICY.ITEMS_PER_ACTIVITY_MAX, V)
    .refine((list) => new Set(list.map((i) => i.item_id)).size === list.length, V),
});
/**
 * Back on the paper: one stored interval. `picker`: it began while UniCou's own camera / photo / file picker was open and
 * lasted longer than the App lets such a leave go unreported.
 */
const leaveEvent = z
  .object({
    id: clientId,
    kind: z.literal('leave'),
    left_at: ms,
    returned_at: ms,
    picker: z.literal(true, V).optional(),
    after_submit: afterSubmit,
  })
  .strict()
  .refine((e) => e.returned_at >= e.left_at, V);
/**
 * Something other than a leave (migration 0001_init.sql): clipboard use on the paper's page (with its action), leaving the full
 * screen the exam asked for, time spent outside it (or `unsupported`: this browser has none), time in UniCou's own picker, a blurred window, printing, several screens, and the native App's split screen / screenshot / recording. `count`: the
 * App folds the repeats of one kind and action within five minutes into one event; `duration_ms` is their total length.
 * `internal`: what was pasted or dropped had been copied on this paper (compared on the device, never sent).
 */
const unsupportedOnly = (e: { action?: string | undefined; duration_ms?: number | undefined }) =>
  e.action === 'unsupported' && e.duration_ms === undefined;
const signalEvent = z
  .object({
    id: clientId,
    kind: z.enum(MONITOR_SIGNAL_KINDS, V),
    at: ms,
    action: z.enum(MONITOR_SIGNAL_ACTIONS, V).optional(),
    count: z.number(V).int(V).min(1, V).max(1000, V).optional(),
    duration_ms: ms.optional(),
    internal: z.literal(true, V).optional(),
    after_submit: afterSubmit,
  })
  .strict()
  .refine((e) => {
    if (e.internal === true && e.action !== 'paste' && e.action !== 'drop') return false;
    if (e.kind === 'clipboard') return e.action !== undefined && e.action !== 'unsupported' && e.duration_ms === undefined;
    if (e.kind === 'no_fullscreen') return e.action === undefined ? e.duration_ms !== undefined : unsupportedOnly(e);
    if (e.kind === 'picker') return e.action === undefined && e.duration_ms !== undefined;
    return e.action === undefined && (e.kind === 'blur' || e.duration_ms === undefined);
  }, V);

export const monitorEventsBody = z
  .object({
    device_id: z.string(V).min(1, V).max(64, V),
    client: z.enum(['web', 'ios', 'android', 'other'], V).optional(),
    /** T-EXAM-12 device type, families only (the App parses the browser itself; the user agent is never sent). */
    os: z.enum(MONITOR_OS, V).optional(),
    browser: z.enum(MONITOR_BROWSERS, V).optional(),
    /** The run the events belong to: another one than the present is refused. */
    run_no: z.number(V).int(V).min(1, V).optional(),
    events: z
      .array(z.discriminatedUnion('kind', [openEvent, beatEvent, awayEvent, itemsEvent, leaveEvent, signalEvent], V), V)
      .min(1, V)
      .max(POLICY.EXAM_MONITOR_BATCH_MAX, V),
  })
  .strict();

export type MonitorEventsBody = z.infer<typeof monitorEventsBody>;
export type MonitorSignalInput = z.infer<typeof signalEvent>;
