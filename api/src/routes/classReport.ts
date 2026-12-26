/**
 * After-class report and pacing timeline (P2-5, P2-7, SDD §22.52.4), course staff only.
 *  - GET /courses/{cid}/class-sessions               sessions with something to report
 *  - GET /courses/{cid}/class-sessions/{sid}/report  participation, correct rate, timeline, misconceptions
 *  - GET /courses/{cid}/learning-gain?pre=&post=     pre-test → post-test over the same students
 */
import { Hono, type MiddlewareHandler } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { requireAuth, signedInWith } from '../middleware/auth';
import { viewerEdgeCache } from '../middleware/cache';
import { getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { params, uuid } from '../schemas/common';
import { classReport, classReportRead, classSessionList, learningGain } from '../services/learning/classReport';

const sessionParam = z.object({ cid: uuid, sid: uuid });
const gainQuery = z.object({ pre: uuid, post: uuid });

const signedInReport = signedInWith((db, _userId, c) => classReportRead(db, c.req.param('cid') ?? '', c.req.param('sid') ?? ''));

// Both reports aggregate a whole class: a per-user limit and the per-course stats_rev edge cache (as the statistics routes).
const reportCache: MiddlewareHandler<AppEnv> = (c, next) => viewerEdgeCache(`class-report/${c.req.param('sid') ?? ''}`)(c, next);
const gainCache: MiddlewareHandler<AppEnv> = (c, next) => viewerEdgeCache('learning-gain')(c, next);

export const classReportRoutes = new Hono<AppEnv>()
  .get('/:cid/class-sessions', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await classSessionList(c.env, getCourse(c).courseId));
  })
  .get(
    '/:cid/class-sessions/:sid/report',
    signedInReport.guard,
    validate('param', sessionParam),
    requireCourseRole(STAFF),
    platformRateLimit('class-report', '30/min'),
    reportCache,
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await classReport(c.env, getCourse(c).courseId, signedInReport.of(c)));
    },
  )
  .get(
    '/:cid/learning-gain',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    validate('query', gainQuery),
    platformRateLimit('learning-gain', '30/min'),
    gainCache,
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const q = c.req.valid('query');
      return c.json(await learningGain(c.env, getCourse(c).courseId, q.pre, q.post));
    },
  );
