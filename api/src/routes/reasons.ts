/**
 * One-line reasons next to choice answers (SDD §22.54.3).
 *  - PUT /activities/{aid}/reasons   staff: ask for a reason, or stop asking
 *  - GET /activities/{aid}/reasons   staff: the closed question's reasons, without names
 */
import { Hono } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import { signedInWith } from '../middleware/auth';
import { BY_ACTIVITY, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { uuid } from '../schemas/common';
import { reasonsRead, reasonsReport, saveAsksReason } from '../services/learning/reasons';
import { activityOf, signedInActivity } from './activityReads';

const aidParam = z.object({ aid: uuid });
const body = z.strictObject({ enabled: z.boolean('explain.validation.enabled') });
const byStaff = requireCourseRole(STAFF, BY_ACTIVITY);

const signedInReasons = signedInWith((db, _userId, c) => reasonsRead(db, c.req.param('aid') ?? ''));

export const reasonRoutes = new Hono<AppEnv>()
  .get('/:aid/reasons', signedInReasons.guard, validate('param', aidParam), byStaff, (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(reasonsReport(signedInReasons.of(c)));
  })
  .put(
    '/:aid/reasons',
    signedInActivity.guard,
    validate('param', aidParam),
    byStaff,
    requireActiveCourse(),
    platformRateLimit('activities-live-patch', '120/min'),
    validate('json', body),
    async (c) => c.json(await saveAsksReason(c.env, activityOf(c), c.req.valid('json').enabled)),
  );
