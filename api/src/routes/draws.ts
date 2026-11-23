/** /api/v1/courses/{cid}/draws (SDD §9.2 POST /courses/{cid}/draws, §10.10; T-INT-01, T-INT-02). */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, requireCourseRole, STAFF, requireActiveCourse } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { drawBody } from '../schemas/draws';
import { createDraw } from '../services/live/draws';
import { requestMeta } from './helpers';

export const drawRoutes = new Hono<AppEnv>().post(
  '/:cid/draws',
  requireAuth(),
  validate('param', params.cid),
  requireCourseRole(STAFF),
  requireActiveCourse(),
  platformRateLimit('draws', '30/min'),
  validate('json', drawBody),
  async (c) => c.json(await createDraw(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c))),
);
