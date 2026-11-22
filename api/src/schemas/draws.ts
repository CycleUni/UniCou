/** POST /courses/{cid}/draws (SDD §9.2, §10.10). Messages are i18n keys (SDD §7 #16). */
import { z } from 'zod';
import { POLICY } from '../lib/policy';
import { uuid } from './common';

export const drawBody = z
  .object({
    scope: z.enum(['all', 'group', 'answered'], 'draw.validation.scope'),
    activity_id: uuid.optional(),
    count: z
      .number('draw.validation.countRange')
      .int('draw.validation.countRange')
      .min(1, 'draw.validation.countRange')
      .max(POLICY.DRAW_COUNT_MAX, 'draw.validation.countRange'),
  })
  .superRefine((b, ctx) => {
    if (b.scope === 'answered' && b.activity_id === undefined)
      ctx.addIssue({ code: 'custom', path: ['activity_id'], message: 'draw.validation.activityRequired' });
    if (b.scope !== 'answered' && b.activity_id !== undefined)
      ctx.addIssue({ code: 'custom', path: ['activity_id'], message: 'draw.validation.activityNotAllowed' });
  });
export type DrawBody = z.output<typeof drawBody>;
