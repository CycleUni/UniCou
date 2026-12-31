/** /api/v1/courses/{cid}/exports, /api/v1/exports/{eid}/download (SDD §9.2 GRD, §15). */
import { Hono } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import { pageQuery } from '../lib/cursor';
import { POLICY } from '../lib/policy';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit, rateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { params, uuid } from '../schemas/common';
import { MVP_KINDS } from '../services/exports/generators';
import { downloadExport, exportJobRead, exportsRead, requestExport } from '../services/exports/exports';
import { getExportLayouts, putExportLayout, savedLayoutsRead } from '../services/exports/layouts';
import { exportLayout, layoutKindParam, putExportLayoutBody } from '../schemas/exports';
import { requestMeta } from './helpers';

const exportBody = z.object({
  kind: z.enum(MVP_KINDS as [string, ...string[]]).transform((k) => k as (typeof MVP_KINDS)[number]),
  format: z.enum(['csv', 'xlsx']).default('csv'),
  params: z
    .strictObject({ activity_id: uuid.optional(), version_no: z.number().int().min(1).optional(), layout: exportLayout.optional() })
    .default({}),
});

// These ride the sign-in check (SDD §22.77) and are used after the course role was checked. A query that does not parse is refused by
// the route's own validation.
const signedInExports = signedInWith((db, _userId, c) => {
  const q = pageQuery.safeParse(c.req.query());
  return q.success ? exportsRead(db, c.req.param('cid') ?? '', q.data) : undefined;
});
const signedInLayouts = signedInWith((db, userId, c) => {
  const at = layoutKindParam.safeParse(c.req.param()).data;
  return at && savedLayoutsRead(db, at.cid, userId, at.kind);
});
const eidParam = z.object({ eid: uuid });
const signedInJob = signedInWith((db, _userId, c) => {
  const id = eidParam.safeParse(c.req.param()).data;
  return id && exportJobRead(db, id.eid);
});

export const courseExportRoutes = new Hono<AppEnv>()
  // School-administration export format (SDD §22.43).
  .get('/:cid/export-layouts/:kind', signedInLayouts.guard, validate('param', layoutKindParam), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(
      await getExportLayouts(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('param').kind, signedInLayouts.of(c)),
    );
  })
  .put(
    '/:cid/export-layouts/:kind',
    signedInLayouts.guard,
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
          signedInLayouts.of(c),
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
  .get(
    '/:cid/exports',
    signedInExports.guard,
    validate('param', params.cid),
    requireCourseRole(STAFF),
    validate('query', pageQuery),
    (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(signedInExports.of(c));
    },
  );

export const exportRoutes = new Hono<AppEnv>().get(
  '/:eid/download',
  signedInJob.guard,
  validate('param', eidParam),
  // requested_by is always staff of the course; any current staff may download (SDD §9.2).
  requireCourseRole(STAFF, (c) => signedInJob.of(c)?.course_id ?? null),
  platformRateLimit('export-download', '30/min'),
  async (c) => downloadExport(c.env, signedInJob.of(c), getAuth(c).userId, requestMeta(c)),
);
