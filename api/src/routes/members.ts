/** /api/v1/courses/{cid}/members, /roster-imports (SDD §9.2 名單). Groups and TAs arrive in v1.1. */
import { Hono, type Context } from 'hono';
import type { AppEnv } from '../env';
import { readCappedText } from '../lib/body';
import { AppError } from '../lib/errors';
import { BODY_LIMITS } from '../lib/limits';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate, validationError } from '../middleware/validate';
import { params } from '../schemas/common';
import { addMemberBody, listMembersQuery, rosterImportBody } from '../schemas/roster';
import { rosterImportCourseId } from '../services/courses/membership';
import { addMember, commitImport, listMembers, previewImport, removeMember } from '../services/roster/roster';
import { requestMeta } from './helpers';

/** Accepts `text/csv` (raw file) or JSON `{csv}`; both capped at ROSTER_IMPORT_BODY_MAX. */
async function readCsvBody(c: Context<AppEnv>): Promise<string> {
  const ct = c.req.header('content-type') ?? '';
  const text = await readCappedText(c.req.raw, BODY_LIMITS.rosterImport);
  if (/^text\/(csv|plain)\b/i.test(ct)) return text;
  if (/^application\/json\b/i.test(ct)) {
    let parsed: unknown;
    try {
      parsed = JSON.parse(text);
    } catch {
      throw validationError({ _: 'common.validation.invalidJson' });
    }
    const r = rosterImportBody.safeParse(parsed);
    if (!r.success) throw validationError({ csv: 'roster.validation.csvEmpty' });
    return r.data.csv;
  }
  throw new AppError('common.errUnsupportedMediaType');
}
/** Marks the route as validated for the zod-coverage test (body checked inside readCsvBody). */
const csvBody = Object.assign(async (_c: Context<AppEnv>, next: () => Promise<void>) => next(), {
  [Symbol.for('unicou.validates')]: 'json',
});

export const memberRoutes = new Hono<AppEnv>()
  .get(
    '/:cid/members',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    validate('query', listMembersQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await listMembers(c.env, getCourse(c).courseId, c.req.valid('query')));
    },
  )

  .post(
    '/:cid/members',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('members', '60/min'),
    validate('json', addMemberBody),
    async (c) => {
      const result = await addMember(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c));
      return c.json(result, result.already_member ? 200 : 201);
    },
  )

  .delete(
    '/:cid/members/:uid',
    requireAuth(),
    validate('param', params.cidUid),
    requireCourseRole(STAFF),
    platformRateLimit('members', '60/min'),
    noBody(),
    async (c) => {
      await removeMember(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('param').uid, requestMeta(c));
      return c.body(null, 204);
    },
  )

  .post(
    '/:cid/roster-imports',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('roster-import', '10/min'),
    csvBody,
    async (c) => c.json(await previewImport(c.env, getCourse(c).courseId, getAuth(c).userId, await readCsvBody(c)), 201),
  );

export const rosterImportRoutes = new Hono<AppEnv>().post(
  '/:iid/commit',
  requireAuth(),
  validate('param', params.iid),
  requireCourseRole(STAFF, (c) => rosterImportCourseId(c.env, c.req.param('iid') ?? '')),
  platformRateLimit('roster-import', '10/min'),
  noBody(),
  async (c) => c.json(await commitImport(c.env, c.req.valid('param').iid, getAuth(c).userId, requestMeta(c))),
);
