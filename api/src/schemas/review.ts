/** Spaced review and study reminders (SDD §22.52). */
import { z } from 'zod';
import { uuid } from './common';

export const reviewQuery = z.object({ course_id: uuid.optional() });

const options = 'review.validation.options';
export const reviewAnswerBody = z.strictObject({ options: z.array(uuid, options).min(1, options).max(20, options) });

const hour = 'review.validation.hour';
export const reminderBody = z
  .strictObject({
    enabled: z.boolean('review.validation.enabled').optional(),
    hour: z.number(hour).int(hour).min(0, hour).max(23, hour).optional(),
  })
  .refine((b) => b.enabled !== undefined || b.hour !== undefined, { error: 'common.validation.nothingToUpdate' });
