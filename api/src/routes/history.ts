/**
 * /api/v1/courses/{cid}/me/* — a student's own history (S-ATT-03, S-GRD-01). Course students only;
 * the course's student_history_enabled switch (T-CRS-08, D-19) gates both: off → 403
 * courses.errHistoryDisabled. Authorisation runs before the per-viewer edge cache (SDD §12.2).
 */
import { Hono, type MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { getAuth, requireAuth } from '../middleware/auth';
import { viewerEdgeCache } from '../middleware/cache';
import { getCourse, requireCourseRole } from '../middleware/courseRole';
import { validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { myAttendance, myStats } from '../services/stats/me';

const requireHistory = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  if (!getCourse(c).studentHistory) throw new AppError('courses.errHistoryDisabled');
  await next();
};

export const historyRoutes = new Hono<AppEnv>()
  .get('/:cid/me/attendance', requireAuth(), validate('param', params.cid), requireCourseRole(['student']), requireHistory(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await myAttendance(c.env, getCourse(c).courseId, getAuth(c).userId));
  })

  .get(
    '/:cid/me/stats',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(['student']),
    requireHistory(),
    viewerEdgeCache('me-stats'),
    async (c) => c.json(await myStats(c.env, getCourse(c).courseId, getAuth(c).userId)),
  );
