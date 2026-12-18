/**
 * Exam proctoring events (T-EXAM-09, S-EXAM-03; D-07; SDD §22.28). Sent by the student's App, never typed by
 * a person, so one validation key covers every shape problem. Client times are the device's clock and only
 * kept for reference; the server stamps its own receive time.
 */
import { z } from 'zod';
import { MONITOR_CLIPBOARD_ACTIONS, MONITOR_SIGNAL_KINDS } from '../db/schema';
import { POLICY } from '../lib/policy';

const V = 'monitor.validation.events';
export const MONITOR_OS = ['windows', 'macos', 'linux', 'chromeos', 'ios', 'android', 'other'] as const;
export const MONITOR_BROWSERS = ['chrome', 'edge', 'firefox', 'safari', 'opera', 'samsung', 'other'] as const;
const clientId = z.string(V).min(1, V).max(64, V);
const ms = z.number(V).int(V).min(0, V).max(8_640_000_000_000, V);

/** The paper is on screen on this device (sent when the paper opens; a second device → multi_device). */
const openEvent = z.strictObject({ id: clientId, kind: z.literal('open'), at: ms });
/** The paper has just left the screen: pushed live to staff only (cleared by the matching `leave`), not stored. */
const awayEvent = z.strictObject({ id: clientId, kind: z.literal('away'), at: ms });
/**
 * Back on the paper: one stored interval. `picker`: it began while UniCou's own camera / photo / file picker was open and
 * lasted longer than the App lets such a leave go unreported.
 */
const leaveEvent = z
  .object({ id: clientId, kind: z.literal('leave'), left_at: ms, returned_at: ms, picker: z.literal(true, V).optional() })
  .strict()
  .refine((e) => e.returned_at >= e.left_at, V);
/**
 * Something other than a leave (migration 0001_init.sql): clipboard use on the paper's page (with its action), leaving the full
 * screen the exam asked for, a blurred window, and the native App's split screen / screenshot / recording. `count`: the
 * App folds the repeats of one kind and action within five minutes into one event.
 */
const signalEvent = z
  .object({
    id: clientId,
    kind: z.enum(MONITOR_SIGNAL_KINDS, V),
    at: ms,
    action: z.enum(MONITOR_CLIPBOARD_ACTIONS, V).optional(),
    count: z.number(V).int(V).min(1, V).max(1000, V).optional(),
  })
  .strict()
  .refine((e) => (e.kind === 'clipboard') === (e.action !== undefined), V);

export const monitorEventsBody = z
  .object({
    device_id: z.string(V).min(1, V).max(64, V),
    client: z.enum(['web', 'ios', 'android', 'other'], V).optional(),
    /** T-EXAM-12 device type, families only (the App parses the browser itself; the user agent is never sent). */
    os: z.enum(MONITOR_OS, V).optional(),
    browser: z.enum(MONITOR_BROWSERS, V).optional(),
    events: z
      .array(z.discriminatedUnion('kind', [openEvent, awayEvent, leaveEvent, signalEvent], V), V)
      .min(1, V)
      .max(POLICY.EXAM_MONITOR_BATCH_MAX, V),
  })
  .strict();

export type MonitorEventsBody = z.infer<typeof monitorEventsBody>;
export type MonitorEventInput = MonitorEventsBody['events'][number];
export type MonitorSignalInput = z.infer<typeof signalEvent>;
