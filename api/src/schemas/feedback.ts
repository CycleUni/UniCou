/** Class feedback (SDD §22.18; T-FBK-03, S-FBK-02). Messages are i18n keys (SDD §7 #16). */
import { z } from 'zod';
import { FEEDBACK_CHOICES } from '../durable-objects/live/units/feedback';

export const feedbackSwitchBody = z.object({ open: z.boolean('feedback.validation.open') }).strict();

/** `null` withdraws the student's current choice. */
export const feedbackVoteBody = z.object({ choice: z.enum(FEEDBACK_CHOICES, 'feedback.validation.choice').nullable() }).strict();
