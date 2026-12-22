/**
 * Weighted course grade (coursework grade, T-GRD-08, SDD §22.19).
 *   GET|PUT /courses/{cid}/grade-scheme   staff: weights, attendance credit rules, student visibility
 *   GET     /courses/{cid}/grades         staff: one row per student by seat, cursor-paged
 *   GET     /courses/{cid}/me/grade       course students, only when the course shows it (403 grades.errHidden)
 * Not edge-cached: exam grading, homework and peer reviews change grades without bumping stats_rev.
 */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { pageQuery } from '../lib/cursor';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { putGradeSchemeBody } from '../schemas/grades';
import { getScheme, gradePage, myGrade, putScheme } from '../services/grades/grades';
import { requestMeta } from './helpers';

export const gradeRoutes = new Hono<AppEnv>()
  .get('/:cid/grade-scheme', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getScheme(c.env, getCourse(c).courseId));
  })

  .put(
    '/:cid/grade-scheme',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('course-update', '60/min'),
    validate('json', putGradeSchemeBody),
    async (c) => c.json(await putScheme(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c))),
  )

  .get('/:cid/grades', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), validate('query', pageQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await gradePage(c.env, getCourse(c).courseId, c.req.valid('query')));
  })

  .get('/:cid/me/grade', requireAuth(), validate('param', params.cid), requireCourseRole(['student']), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await myGrade(c.env, getCourse(c).courseId, getAuth(c).userId));
  });
