/**
 * After-class report and pacing timeline (P2-5, P2-7, SDD §22.52.4), course staff only.
 *  - GET /courses/{cid}/class-sessions               sessions with something to report
 *  - GET /courses/{cid}/class-sessions/{sid}/report  participation, correct rate, timeline, misconceptions
 *  - GET /courses/{cid}/learning-gain?pre=&post=     pre-test → post-test over the same students
 */
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { requireAuth } from '../middleware/auth';
import { getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { validate } from '../middleware/validate';
import { params, uuid } from '../schemas/common';
import { classReport, classSessionList, learningGain } from '../services/learning/classReport';

const sessionParam = z.object({ cid: uuid, sid: uuid });
const gainQuery = z.object({ pre: uuid, post: uuid });

export const classReportRoutes = new Hono<AppEnv>()
  .get('/:cid/class-sessions', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await classSessionList(c.env, getCourse(c).courseId));
  })
  .get('/:cid/class-sessions/:sid/report', requireAuth(), validate('param', sessionParam), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await classReport(c.env, getCourse(c).courseId, c.req.valid('param').sid));
  })
  .get(
    '/:cid/learning-gain',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    validate('query', gainQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const q = c.req.valid('query');
      return c.json(await learningGain(c.env, getCourse(c).courseId, q.pre, q.post));
    },
  );
