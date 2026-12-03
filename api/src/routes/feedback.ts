/**
 * /api/v1/courses/{cid}/live-feedback (SDD §22.18; T-FBK-03, S-FBK-02, D-17). Everything lives in the course's
 * CourseLive DO; the Worker only authenticates, checks the course role and rate-limits. Nothing touches D1
 * beyond the membership check. Current state comes with the live snapshot (GET /courses/{cid}/live and WS).
 */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { feedbackSwitchBody, feedbackVoteBody } from '../schemas/feedback';
import { liveStub, unwrap } from '../services/live/liveClient';

export const feedbackRoutes = new Hono<AppEnv>()
  // Teacher switch: on starts a new round, off deletes the votes.
  .put(
    '/:cid/live-feedback',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('live-feedback-switch', '30/min'),
    validate('json', feedbackSwitchBody),
    async (c) => {
      const cid = getCourse(c).courseId;
      return c.json(unwrap(await liveStub(c.env, cid).setFeedback({ courseId: cid, open: c.req.valid('json').open })));
    },
  )
  .post(
    '/:cid/live-feedback/reset',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('live-feedback-switch', '30/min'),
    noBody(),
    async (c) => {
      const cid = getCourse(c).courseId;
      return c.json(unwrap(await liveStub(c.env, cid).resetFeedback({ courseId: cid })));
    },
  )
  // Student tap: PUT, so a retry is naturally idempotent (the latest choice wins).
  .put(
    '/:cid/live-feedback/mine',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(['student']),
    requireActiveCourse(),
    platformRateLimit('live-feedback', '30/min'),
    validate('json', feedbackVoteBody),
    async (c) => {
      const course = getCourse(c);
      const actor = { userId: getAuth(c).userId, courseRole: course.role, displayName: '' };
      return c.json(
        unwrap(
          await liveStub(c.env, course.courseId).sendFeedback({ courseId: course.courseId, actor, choice: c.req.valid('json').choice }),
        ),
      );
    },
  );
