/** /api/v1/courses/{cid}/exports, /api/v1/exports/{eid}/download (SDD §9.2 GRD, §15). */
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { pageQuery } from '../lib/cursor';
import { POLICY } from '../lib/policy';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit, rateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { params, uuid } from '../schemas/common';
import { MVP_KINDS } from '../services/exports/generators';
import { downloadExport, exportCourseId, listExports, requestExport } from '../services/exports/exports';
import { getExportLayouts, putExportLayout } from '../services/exports/layouts';
import { exportLayout, layoutKindParam, putExportLayoutBody } from '../schemas/exports';
import { requestMeta } from './helpers';

const exportBody = z.object({
  kind: z.enum(MVP_KINDS as [string, ...string[]]).transform((k) => k as (typeof MVP_KINDS)[number]),
  format: z.enum(['csv', 'xlsx']).default('csv'),
  params: z.strictObject({ activity_id: uuid.optional(), layout: exportLayout.optional() }).default({}),
});

export const courseExportRoutes = new Hono<AppEnv>()
  // School-administration export format (SDD §22.43).
  .get('/:cid/export-layouts/:kind', requireAuth(), validate('param', layoutKindParam), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getExportLayouts(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('param').kind));
  })
  .put(
    '/:cid/export-layouts/:kind',
    requireAuth(),
    validate('param', layoutKindParam),
    requireCourseRole(STAFF),
    platformRateLimit('course-update', '60/min'),
    validate('json', putExportLayoutBody),
    async (c) =>
      c.json(
        await putExportLayout(
          c.env,
          getCourse(c).courseId,
          getAuth(c).userId,
          c.req.valid('param').kind,
          c.req.valid('json'),
          requestMeta(c),
        ),
      ),
  )
  .post(
    '/:cid/exports',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    rateLimit('export', POLICY.EXPORT_LIMIT),
    validate('json', exportBody),
    async (c) => c.json(await requestExport(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c)), 202),
  )
  .get('/:cid/exports', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), validate('query', pageQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listExports(c.env, getCourse(c).courseId, c.req.valid('query')));
  });

export const exportRoutes = new Hono<AppEnv>().get(
  '/:eid/download',
  requireAuth(),
  validate('param', z.object({ eid: uuid })),
  // requested_by is always staff of the course; any current staff may download (SDD §9.2).
  requireCourseRole(STAFF, (c) => exportCourseId(c.env, c.req.param('eid') ?? '')),
  platformRateLimit('export-download', '30/min'),
  async (c) => downloadExport(c.env, c.req.valid('param').eid, getAuth(c).userId, requestMeta(c)),
);
