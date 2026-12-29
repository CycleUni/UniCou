/** /api/v1/courses/{cid}/gradebook (SDD §22.43, P1-18): filling the school's gradebook. Staff; nothing is stored. */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { gradebookFillBody, gradebookInspectBody, gradebookPreflightBody } from '../schemas/gradebook';
import {
  fillGradebook,
  gradebookSourcesFrom,
  gradebookSourcesRead,
  inspectGradebook,
  preflightGradebook,
} from '../services/grades/gradebook';
import { requestMeta } from './helpers';

const signedInSources = signedInWith((db, _userId, c) => {
  const id = params.cid.safeParse(c.req.param()).data;
  return id && gradebookSourcesRead(db, id.cid);
});

export const gradebookRoutes = new Hono<AppEnv>()
  .get('/:cid/gradebook/sources', signedInSources.guard, validate('param', params.cid), requireCourseRole(STAFF), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(gradebookSourcesFrom(signedInSources.of(c), getAuth(c).locale));
  })
  .post(
    '/:cid/gradebook/inspect',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('gradebook', '30/min'),
    validate('json', gradebookInspectBody, { limit: 'gradebook' }),
    (c) => c.json(inspectGradebook(c.req.valid('json'))),
  )
  .post(
    '/:cid/gradebook/preflight',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('gradebook', '30/min'),
    validate('json', gradebookPreflightBody, { limit: 'gradebook' }),
    async (c) => c.json(await preflightGradebook(c.env, getCourse(c).courseId, c.req.valid('json'))),
  )
  .post(
    '/:cid/gradebook/fill',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('gradebook', '30/min'),
    validate('json', gradebookFillBody, { limit: 'gradebook' }),
    async (c) => {
      const bytes = await fillGradebook(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c));
      c.header('Content-Type', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
      c.header('Content-Disposition', 'attachment; filename="gradebook.xlsx"');
      c.header('Cache-Control', 'private, no-store');
      return c.body(bytes.slice().buffer);
    },
  );
