/**
 * /api/v1/courses/{cid}/projector (SDD §22.51.1): the cursor a teacher's phone uses to drive their own
 * projector. Course staff only. Opening, stopping and revealing stay on the activity routes.
 */
import { Hono } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { params, uuid } from '../schemas/common';
import { activityCourseId } from '../services/courses/membership';
import { liveStub, unwrap } from '../services/live/liveClient';

const cursorBody = z.strictObject({
  activity_id: uuid,
  item: z.number().int().min(0).max(999),
});

export const projectorRoutes = new Hono<AppEnv>()
  .get('/:cid/projector', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    const { courseId } = getCourse(c);
    c.header('Cache-Control', 'private, no-store');
    return c.json(unwrap(await liveStub(c.env, courseId).projector({ courseId, userId: getAuth(c).userId })));
  })
  .put(
    '/:cid/projector',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('projector', '120/min'),
    validate('json', cursorBody),
    async (c) => {
      const { courseId } = getCourse(c);
      const set = c.req.valid('json');
      if ((await activityCourseId(c.env, set.activity_id)) !== courseId) throw new AppError('common.errNotFound');
      return c.json(unwrap(await liveStub(c.env, courseId).projector({ courseId, userId: getAuth(c).userId, set })));
    },
  );
