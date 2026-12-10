/**
 * Peer instruction, transfer checks and confidence calibration (SDD §22.49).
 *  - GET  /activities/{aid}/learning        staff: settings and the current run's class totals
 *  - PUT  /activities/{aid}/learning        staff: confidence on/off, linked transfer question
 *  - POST /activities/{aid}/rounds          staff: start / end the discussion between the two votes
 *  - POST /activities/{aid}/transfer/push   staff: end this question (answer not shown) and open the transfer one
 *  - GET  /courses/{cid}/calibration        staff: class calibration and overconfident questions
 *  - GET  /courses/{cid}/my-calibration     student: own calibration and what to look at again
 */
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { params, uuid } from '../schemas/common';
import { learningSettingsBody, roundsBody } from '../schemas/learning';
import { activityCourseId } from '../services/courses/membership';
import { courseCalibration, myCalibration } from '../services/learning/calibration';
import { activityLearningReport, pushTransfer, runRound, saveLearningSettings } from '../services/learning/learning';

const aidParam = z.object({ aid: uuid });
const byActivity = (roles: Parameters<typeof requireCourseRole>[0]) =>
  requireCourseRole(roles, (c) => activityCourseId(c.env, c.req.param('aid') ?? ''));

export const activityLearningRoutes = new Hono<AppEnv>()
  .get('/:aid/learning', requireAuth(), validate('param', aidParam), byActivity(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await activityLearningReport(c.env, c.req.valid('param').aid));
  })
  .put(
    '/:aid/learning',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-live-patch', '120/min'),
    validate('json', learningSettingsBody),
    async (c) => c.json(await saveLearningSettings(c.env, c.req.valid('param').aid, c.req.valid('json'))),
  )
  .post(
    '/:aid/rounds',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-live', '60/min'),
    validate('json', roundsBody),
    async (c) => c.json(await runRound(c.env, c.req.valid('param').aid, c.req.valid('json'))),
  )
  .post(
    '/:aid/transfer/push',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-live', '60/min'),
    noBody(),
    async (c) => c.json(await pushTransfer(c.env, c.req.valid('param').aid)),
  );

export const courseLearningRoutes = new Hono<AppEnv>()
  .get('/:cid/calibration', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await courseCalibration(c.env, getCourse(c).courseId));
  })
  .get('/:cid/my-calibration', requireAuth(), validate('param', params.cid), requireCourseRole(['student']), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const course = getCourse(c);
    return c.json(await myCalibration(c.env, course.courseId, getAuth(c).userId, course.studentHistory));
  });
