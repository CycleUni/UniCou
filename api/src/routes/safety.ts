/**
 * Reporting and blocking (SDD §22.63; App Store Guideline 1.2).
 *  /me/blocks: the people I blocked; block and unblock.
 *  /reports: report a discussion reply, a class Q&A question, a person or a shared question set.
 *  /courses/{cid}/reports: the course's open reports for its staff, and marking one handled.
 * Platform admins see every report under /admin/reports (routes/admin.ts).
 */
import { Hono, type MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { blockBody, courseReportParams, reportBody } from '../schemas/safety';
import { blocksRead, blockUser, createReport, listCourseReports, resolveReport, unblockUser } from '../services/safety/safety';
import { requestMeta } from './helpers';

const noStore: MiddlewareHandler<AppEnv> = async (c, next) => {
  await next();
  c.header('Cache-Control', 'private, no-store');
};

const signedInBlocks = signedInWith(blocksRead);

export const blockRoutes = new Hono<AppEnv>()
  .use('*', noStore)
  .get('/', signedInBlocks.guard, (c) => c.json(signedInBlocks.of(c)))
  .post('/', requireAuth(), platformRateLimit('me-update', '30/min'), validate('json', blockBody), async (c) => {
    await blockUser(c.env, getAuth(c).userId, c.req.valid('json').user_id);
    return c.body(null, 204);
  })
  .delete('/:uid', requireAuth(), platformRateLimit('me-update', '30/min'), validate('param', params.uid), noBody(), async (c) => {
    await unblockUser(c.env, getAuth(c).userId, c.req.valid('param').uid);
    return c.body(null, 204);
  });

export const reportRoutes = new Hono<AppEnv>()
  .use('*', noStore)
  // A report is one row; a tight limit keeps it from being used to flood staff.
  .post('/', requireAuth(), platformRateLimit('report', '10/min'), validate('json', reportBody), async (c) => {
    await createReport(c.env, getAuth(c).userId, c.req.valid('json'));
    return c.body(null, 204);
  });

export const courseReportRoutes = new Hono<AppEnv>()
  .get('/:cid/reports', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listCourseReports(c.env, getCourse(c).courseId));
  })
  .post(
    '/:cid/reports/:rid/resolve',
    requireAuth(),
    validate('param', courseReportParams),
    requireCourseRole(STAFF),
    platformRateLimit('report-resolve', '60/min'),
    noBody(),
    async (c) => {
      await resolveReport(c.env, c.req.valid('param').rid, getAuth(c).userId, getCourse(c).courseId, requestMeta(c));
      return c.body(null, 204);
    },
  );
