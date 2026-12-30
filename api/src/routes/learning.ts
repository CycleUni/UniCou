/**
 * Peer instruction, transfer checks and confidence calibration (SDD §22.49).
 *  - GET  /activities/{aid}/learning        staff: settings and the current run's class totals
 *  - PUT  /activities/{aid}/learning        staff: confidence on/off, linked transfer question
 *  - POST /activities/{aid}/rounds          staff: start / end the discussion between the two votes
 *  - POST /activities/{aid}/transfer/push   staff: end this question (answer not shown) and open the transfer one
 *  - GET  /activities/{aid}/decision        staff: the decision card and, for a verification question, its verdict (§22.57.2)
 *  - POST /activities/{aid}/decision        staff: stop taking answers and compute the card
 *  - POST /activities/{aid}/decision/action staff: discuss / verify / advance / ignore
 *  - PUT  /activities/{aid}/decision/reason staff: optional reason for not following the suggestion
 *  - GET  /activities/{aid}/transfer/suggestions  staff: questions worth linking as the verification one
 *  - GET  /courses/{cid}/calibration        staff: class calibration and overconfident questions
 *  - GET  /courses/{cid}/my-calibration     student: own calibration and what to look at again
 */
import { Hono, type MiddlewareHandler } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { viewerEdgeCache } from '../middleware/cache';
import { BY_ACTIVITY, getCourse, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { params, uuid } from '../schemas/common';
import { decisionActionBody, decisionReasonBody, learningSettingsBody, roundsBody } from '../schemas/learning';
import { courseCalibration, myCalibration } from '../services/learning/calibration';
import {
  actOnDecision,
  requireDecisionCards,
  saveOverrideReason,
  takeDecision,
  transferSuggestions,
  viewDecision,
} from '../services/learning/decisionCard';
import { activityLearningReport, learningRead, pushTransfer, runRound, saveLearningSettings } from '../services/learning/learning';
import { activityOf, signedInActivity } from './activityReads';

const aidParam = z.object({ aid: uuid });
const byActivity = (roles: Parameters<typeof requireCourseRole>[0]) => requireCourseRole(roles, BY_ACTIVITY);

const signedInLearning = signedInWith((db, _userId, c) => learningRead(db, c.req.param('aid') ?? ''));

export const activityLearningRoutes = new Hono<AppEnv>()
  .get('/:aid/learning', signedInLearning.guard, validate('param', aidParam), byActivity(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await activityLearningReport(c.env, signedInLearning.of(c)));
  })
  .put(
    '/:aid/learning',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-live-patch', '120/min'),
    validate('json', learningSettingsBody),
    async (c) => c.json(await saveLearningSettings(c.env, activityOf(c), c.req.valid('json'))),
  )
  .post(
    '/:aid/rounds',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-live', '60/min'),
    validate('json', roundsBody),
    async (c) => c.json(await runRound(c.env, activityOf(c), c.req.valid('json'))),
  )
  .post(
    '/:aid/transfer/push',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-live', '60/min'),
    noBody(),
    async (c) => c.json(await pushTransfer(c.env, activityOf(c))),
  );

/** SDD §22.57.2: 404 while the DECISION_CARD_ENABLED var is off. */
const decisionCards: MiddlewareHandler<AppEnv> = async (c, next) => {
  requireDecisionCards(c.env);
  await next();
};

export const decisionRoutes = new Hono<AppEnv>()
  .get('/:aid/decision', signedInActivity.guard, validate('param', aidParam), byActivity(STAFF), decisionCards, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await viewDecision(c.env, activityOf(c)));
  })
  .post(
    '/:aid/decision',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    decisionCards,
    requireActiveCourse(),
    platformRateLimit('activities-live', '60/min'),
    noBody(),
    async (c) => c.json(await takeDecision(c.env, activityOf(c))),
  )
  .post(
    '/:aid/decision/action',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    decisionCards,
    requireActiveCourse(),
    platformRateLimit('activities-live', '60/min'),
    validate('json', decisionActionBody),
    async (c) => c.json(await actOnDecision(c.env, activityOf(c), c.req.valid('json').action)),
  )
  .put(
    '/:aid/decision/reason',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    decisionCards,
    requireActiveCourse(),
    platformRateLimit('activities-live-patch', '120/min'),
    validate('json', decisionReasonBody),
    async (c) => c.json(await saveOverrideReason(c.env, activityOf(c), c.req.valid('json').reason)),
  )
  .get('/:aid/transfer/suggestions', signedInActivity.guard, validate('param', aidParam), byActivity(STAFF), decisionCards, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await transferSuggestions(c.env, activityOf(c)));
  });

export const courseLearningRoutes = new Hono<AppEnv>()
  .get(
    '/:cid/calibration',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    viewerEdgeCache('calibration'),
    async (c) => c.json(await courseCalibration(c.env, getCourse(c).courseId)),
  )
  .get('/:cid/my-calibration', requireAuth(), validate('param', params.cid), requireCourseRole(['student']), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const course = getCourse(c);
    return c.json(await myCalibration(c.env, course.courseId, getAuth(c).userId, course.studentHistory));
  });
