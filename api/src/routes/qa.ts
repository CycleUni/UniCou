/**
 * /api/v1/courses/{cid}/live-qa (SDD §22.21; T-INT-05/06, S-INT-03/04, D-05, D-22). The wall lives in the
 * course's CourseLive DO; the Worker only authenticates, checks the course role and rate-limits. Nothing touches
 * D1 beyond the membership check. The current wall comes with the live snapshot (GET /courses/{cid}/live and WS).
 * Archived courses are read-only (requireActiveCourse on every write).
 */
import { Hono } from 'hono';
import type { Context } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { qaAskBody, qaModerateBody, qaParams, qaSwitchBody, qaVoteBody } from '../schemas/qa';
import { liveStub, unwrap } from '../services/live/liveClient';

const actorOf = (c: Context<AppEnv>) => {
  const course = getCourse(c);
  return { courseId: course.courseId, actor: { userId: getAuth(c).userId, courseRole: course.role, displayName: '' } };
};

export const qaRoutes = new Hono<AppEnv>()
  // Teacher switch: off stops new questions and votes; the list stays until cleared.
  .put(
    '/:cid/live-qa',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('live-qa-switch', '30/min'),
    validate('json', qaSwitchBody),
    async (c) => {
      const { courseId, actor } = actorOf(c);
      return c.json(unwrap(await liveStub(c.env, courseId).setQa({ courseId, actor, open: c.req.valid('json').open })));
    },
  )
  .post(
    '/:cid/live-qa/clear',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('live-qa-switch', '30/min'),
    noBody(),
    async (c) => {
      const courseId = getCourse(c).courseId;
      return c.json(unwrap(await liveStub(c.env, courseId).clearQaWall({ courseId })));
    },
  )
  // A student's question (the DO adds a per-student cooldown and cap on top of this limit).
  .post(
    '/:cid/live-qa/questions',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(['student']),
    requireActiveCourse(),
    platformRateLimit('live-qa-ask', '10/min'),
    validate('json', qaAskBody),
    async (c) => {
      const { courseId, actor } = actorOf(c);
      return c.json(unwrap(await liveStub(c.env, courseId).askQa({ courseId, actor, text: c.req.valid('json').text })), 201);
    },
  )
  // The author withdraws their own question.
  .delete(
    '/:cid/live-qa/questions/:qid',
    requireAuth(),
    validate('param', qaParams),
    requireCourseRole(['student']),
    requireActiveCourse(),
    platformRateLimit('live-qa-ask', '10/min'),
    noBody(),
    async (c) => {
      const { courseId, actor } = actorOf(c);
      unwrap(await liveStub(c.env, courseId).withdrawQa({ courseId, actor, questionId: c.req.valid('param').qid }));
      return c.body(null, 204);
    },
  )
  // Upvote: PUT, so a retry is naturally idempotent (one vote per student and question).
  .put(
    '/:cid/live-qa/questions/:qid/vote',
    requireAuth(),
    validate('param', qaParams),
    requireCourseRole(['student']),
    requireActiveCourse(),
    platformRateLimit('live-qa-vote', '60/min'),
    validate('json', qaVoteBody),
    async (c) => {
      const { courseId, actor } = actorOf(c);
      const questionId = c.req.valid('param').qid;
      return c.json(unwrap(await liveStub(c.env, courseId).voteQa({ courseId, actor, questionId, up: c.req.valid('json').up })));
    },
  )
  // Staff moderation: answered / pinned / hidden.
  .patch(
    '/:cid/live-qa/questions/:qid',
    requireAuth(),
    validate('param', qaParams),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('live-qa-switch', '30/min'),
    validate('json', qaModerateBody),
    async (c) => {
      const { courseId, actor } = actorOf(c);
      const questionId = c.req.valid('param').qid;
      return c.json(unwrap(await liveStub(c.env, courseId).moderateQa({ courseId, actor, questionId, patch: c.req.valid('json') })));
    },
  );
