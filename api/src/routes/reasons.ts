/**
 * One-line reasons next to choice answers (SDD §22.54.3).
 *  - PUT /activities/{aid}/reasons   staff: ask for a reason, or stop asking
 *  - GET /activities/{aid}/reasons   staff: the closed question's reasons, without names
 */
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { requireAuth } from '../middleware/auth';
import { BY_ACTIVITY, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { uuid } from '../schemas/common';
import { reasonsReport, saveAsksReason } from '../services/learning/reasons';

const aidParam = z.object({ aid: uuid });
const body = z.strictObject({ enabled: z.boolean('explain.validation.enabled') });
const byStaff = requireCourseRole(STAFF, BY_ACTIVITY);

export const reasonRoutes = new Hono<AppEnv>()
  .get('/:aid/reasons', requireAuth(), validate('param', aidParam), byStaff, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await reasonsReport(c.env, c.req.valid('param').aid));
  })
  .put(
    '/:aid/reasons',
    requireAuth(),
    validate('param', aidParam),
    byStaff,
    requireActiveCourse(),
    platformRateLimit('activities-live-patch', '120/min'),
    validate('json', body),
    async (c) => c.json(await saveAsksReason(c.env, c.req.valid('param').aid, c.req.valid('json').enabled)),
  );
