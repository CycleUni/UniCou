/** Class feedback (SDD §22.18; T-FBK-03, S-FBK-02). Messages are i18n keys (SDD §7 #16). */
import * as z from 'zod';
import { FEEDBACK_CHOICES } from '../durable-objects/live/units/feedback';
import { PULSE_AXES } from '../durable-objects/live/units/pulse';

export const feedbackSwitchBody = z.strictObject({ open: z.boolean('feedback.validation.open') });

/** `null` withdraws the student's current choice. */
export const feedbackVoteBody = z.strictObject({ choice: z.enum(FEEDBACK_CHOICES, 'feedback.validation.choice').nullable() });

/** One answer to the 30-second pulse (SDD §22.57): all three axes at once, only the first one counts. */
export const pulseAnswerBody = z.strictObject({
  understanding: z.enum(PULSE_AXES.understanding, 'feedback.validation.choice'),
  pace: z.enum(PULSE_AXES.pace, 'feedback.validation.choice'),
  volume: z.enum(PULSE_AXES.volume, 'feedback.validation.choice'),
});
