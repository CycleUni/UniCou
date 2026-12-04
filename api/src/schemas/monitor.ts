/**
 * Exam proctoring events (T-EXAM-09, S-EXAM-03; D-07; SDD §22.28). Sent by the student's App, never typed by
 * a person, so one validation key covers every shape problem. Client times are the device's clock and only
 * kept for reference; the server stamps its own receive time.
 */
import { z } from 'zod';
import { POLICY } from '../lib/policy';

const V = 'monitor.validation.events';
const clientId = z.string(V).min(1, V).max(64, V);
const ms = z.number(V).int(V).min(0, V).max(8_640_000_000_000, V);

/** The paper is on screen on this device (sent when the paper opens; a second device → multi_device). */
const openEvent = z.object({ id: clientId, kind: z.literal('open'), at: ms }).strict();
/** The paper has just left the screen: pushed live to staff only (cleared by the matching `leave`), not stored. */
const awayEvent = z.object({ id: clientId, kind: z.literal('away'), at: ms }).strict();
/** Back on the paper: one stored interval. */
const leaveEvent = z
  .object({ id: clientId, kind: z.literal('leave'), left_at: ms, returned_at: ms })
  .strict()
  .refine((e) => e.returned_at >= e.left_at, V);

export const monitorEventsBody = z
  .object({
    device_id: z.string(V).min(1, V).max(64, V),
    client: z.enum(['web', 'ios', 'android', 'other'], V).optional(),
    events: z
      .array(z.discriminatedUnion('kind', [openEvent, awayEvent, leaveEvent], V), V)
      .min(1, V)
      .max(POLICY.EXAM_MONITOR_BATCH_MAX, V),
  })
  .strict();

export type MonitorEventsBody = z.infer<typeof monitorEventsBody>;
export type MonitorEventInput = MonitorEventsBody['events'][number];
