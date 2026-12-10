/** Class feedback (SDD §22.18; T-FBK-03, S-FBK-02). Messages are i18n keys (SDD §7 #16). */
import { z } from 'zod';
import { FEEDBACK_CHOICES } from '../durable-objects/live/units/feedback';

export const feedbackSwitchBody = z.strictObject({ open: z.boolean('feedback.validation.open') });

/** `null` withdraws the student's current choice. */
export const feedbackVoteBody = z.strictObject({ choice: z.enum(FEEDBACK_CHOICES, 'feedback.validation.choice').nullable() });
