/** POST /courses/{cid}/draws (SDD §9.2, §10.10). Messages are i18n keys (SDD §7 #16). */
import * as z from 'zod';
import { POLICY } from '../lib/policy';
import { uuid } from './common';

export const drawBody = z
  .object({
    scope: z.enum(['all', 'group', 'answered', 'option'], 'draw.validation.scope'),
    activity_id: uuid.optional(),
    /** scope `option` (T-INT-03): draw only among students who picked this option of the activity. */
    option_id: uuid.optional(),
    /** scope `option`, instead of option_id: draw among students who answered "Other" on this single-choice item (T-QST-13). */
    other_item_id: uuid.optional(),
    count: z
      .number('draw.validation.countRange')
      .int('draw.validation.countRange')
      .min(1, 'draw.validation.countRange')
      .max(POLICY.DRAW_COUNT_MAX, 'draw.validation.countRange'),
  })
  .superRefine((b, ctx) => {
    const needsActivity = b.scope === 'answered' || b.scope === 'option';
    if (needsActivity && b.activity_id === undefined)
      ctx.addIssue({ code: 'custom', path: ['activity_id'], message: 'draw.validation.activityRequired' });
    if (!needsActivity && b.activity_id !== undefined)
      ctx.addIssue({ code: 'custom', path: ['activity_id'], message: 'draw.validation.activityNotAllowed' });
    // scope option: exactly one of option_id / other_item_id.
    if (b.scope === 'option' && (b.option_id === undefined) === (b.other_item_id === undefined))
      ctx.addIssue({ code: 'custom', path: ['option_id'], message: 'draw.validation.optionRequired' });
    if (b.scope !== 'option' && b.option_id !== undefined)
      ctx.addIssue({ code: 'custom', path: ['option_id'], message: 'draw.validation.optionNotAllowed' });
    if (b.scope !== 'option' && b.other_item_id !== undefined)
      ctx.addIssue({ code: 'custom', path: ['other_item_id'], message: 'draw.validation.optionNotAllowed' });
  });
export type DrawBody = z.output<typeof drawBody>;
