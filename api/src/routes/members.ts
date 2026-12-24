/** /api/v1/courses/{cid}/members, /roster-imports, /groups (SDD §9.2, roster and groups). TAs arrive with M5-B02. */
import { Hono, type Context } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { readCapped } from '../lib/body';
import { AppError } from '../lib/errors';
import { BODY_LIMITS } from '../lib/limits';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, isStaff, MEMBER, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { issuesToFields, noBody, validate, validationError } from '../middleware/validate';
import { params, uuid } from '../schemas/common';
import {
  addMemberBody,
  autoGroupBody,
  createGroupBody,
  groupMembersBody,
  listMembersQuery,
  reorderBody,
  confirmNumbersBody,
  rosterImportBody,
  rosterImportQuery,
  settleStudentNoBody,
  updateGroupBody,
  updateMemberBody,
} from '../schemas/roster';
import { autoGroups, createGroup, deleteGroup, disbandAll, listGroups, setGroupMembers, updateGroup } from '../services/roster/groups';
import type { ImportSource } from '../services/roster/importParse';
import { commitMatch } from '../services/roster/matchImport';
import { rosterImportCourseId } from '../services/courses/membership';
import { renewCourseInvites } from '../services/roster/invites';
import {
  addMember,
  commitImport,
  leaveCourse,
  listMembers,
  previewRoster,
  removeMember,
  reorderMembers,
  setMemberStudentNo,
} from '../services/roster/roster';
import { freezeRoster, freezeState, listRosterDiffs, setAuditing, unfreezeRoster } from '../services/roster/enrolment';
import { requestMeta } from './helpers';

const ROSTER_FILE_TYPE =
  /^(text\/(csv|plain)|application\/(octet-stream|vnd\.openxmlformats-officedocument\.spreadsheetml\.sheet|vnd\.ms-excel))\b/i;

/**
 * Accepts a raw file (csv, xlsx or a school report; `?email_domain=` optional) or JSON `{csv | paste, email_domain?}`;
 * both capped at ROSTER_IMPORT_BODY_MAX.
 */
async function readImportBody(c: Context<AppEnv>): Promise<ImportSource> {
  const ct = c.req.header('content-type') ?? '';
  const file = await readCapped(c.req.raw, BODY_LIMITS.rosterImport);
  if (ROSTER_FILE_TYPE.test(ct)) {
    const q = rosterImportQuery.safeParse(c.req.query());
    if (!q.success) throw validationError(issuesToFields(q.error.issues));
    // text/csv is what Apps before SDD §22.88 send: they cannot show a comparison by student number.
    const { email_domain } = q.data;
    return /^text\//i.test(ct) ? { csv: new TextDecoder().decode(file), email_domain } : { file, email_domain, match: true };
  }
  if (/^application\/json\b/i.test(ct)) {
    let parsed: unknown;
    try {
      parsed = JSON.parse(new TextDecoder().decode(file));
    } catch {
      throw validationError({ _: 'common.validation.invalidJson' });
    }
    const r = rosterImportBody.safeParse(parsed);
    if (!r.success) throw validationError(issuesToFields(r.error.issues));
    return r.data;
  }
  throw new AppError('common.errUnsupportedMediaType');
}
/** Marks the route as validated for the zod-coverage test (body checked inside readImportBody). */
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
      return c.json(await listMembers(c.env, getCourse(c).courseId, c.req.valid('query'), getAuth(c).userId));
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

  // Add/drop (SDD §22.43): the auditing-student flag, difference reports and freezing the official roster.
  .patch(
    '/:cid/members/:uid',
    requireAuth(),
    validate('param', params.cidUid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('members', '60/min'),
    validate('json', updateMemberBody),
    async (c) =>
      c.json(
        await setAuditing(
          c.env,
          getCourse(c).courseId,
          getAuth(c).userId,
          c.req.valid('param').uid,
          c.req.valid('json').auditing,
          requestMeta(c),
        ),
      ),
  )
  // SDD §22.69: staff settle a student number (confirm a claim, set another, or clear it).
  .patch(
    '/:cid/members/:uid/student-no',
    requireAuth(),
    validate('param', params.cidUid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('members', '60/min'),
    validate('json', settleStudentNoBody),
    async (c) =>
      c.json(
        await setMemberStudentNo(
          c.env,
          getCourse(c).courseId,
          getAuth(c).userId,
          c.req.valid('param').uid,
          c.req.valid('json'),
          requestMeta(c),
        ),
      ),
  )
  .get('/:cid/roster-diffs', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listRosterDiffs(c.env, getCourse(c).courseId));
  })
  .get('/:cid/roster-freeze', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await freezeState(c.env, getCourse(c).courseId));
  })
  // Teachers of the course only: it fixes the grade denominator.
  .post(
    '/:cid/roster-freeze',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(['owner']),
    requireActiveCourse(),
    platformRateLimit('members-reorder', '30/min'),
    noBody(),
    async (c) => c.json(await freezeRoster(c.env, getCourse(c).courseId, getAuth(c).userId, requestMeta(c))),
  )
  .delete(
    '/:cid/roster-freeze',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(['owner']),
    requireActiveCourse(),
    platformRateLimit('members-reorder', '30/min'),
    noBody(),
    async (c) => c.json(await unfreezeRoster(c.env, getCourse(c).courseId, getAuth(c).userId, requestMeta(c))),
  )

  // Renew unclaimed invitations: every one of the course's, or one member's.
  .post(
    '/:cid/invites/renew',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('invite-renew-all', '10/min'),
    noBody(),
    async (c) => c.json(await renewCourseInvites(c.env, getCourse(c).courseId, getAuth(c).userId, requestMeta(c))),
  )
  .post(
    '/:cid/members/:uid/invite/renew',
    requireAuth(),
    validate('param', params.cidUid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('members', '60/min'),
    noBody(),
    async (c) =>
      c.json(await renewCourseInvites(c.env, getCourse(c).courseId, getAuth(c).userId, requestMeta(c), c.req.valid('param').uid)),
  )

  // A student leaves the course (22.12); works on archived courses too.
  .post(
    '/:cid/leave',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(['student']),
    platformRateLimit('members', '60/min'),
    noBody(),
    async (c) => {
      await leaveCourse(c.env, getCourse(c).courseId, getAuth(c).userId, requestMeta(c));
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
    async (c) => c.json(await previewRoster(c.env, getCourse(c).courseId, getAuth(c).userId, await readImportBody(c)), 201),
  )

  .post(
    '/:cid/members/reorder',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('members-reorder', '30/min'),
    validate('json', reorderBody),
    async (c) => c.json(await reorderMembers(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c))),
  )

  // ── groups (T-ROS-08～09, S-ROS-01) ───────────────────
  .get('/:cid/groups', requireAuth(), validate('param', params.cid), requireCourseRole(MEMBER), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const course = getCourse(c);
    return c.json(await listGroups(c.env, course.courseId, { userId: getAuth(c).userId, staff: isStaff(course.role) }));
  })
  .post(
    '/:cid/groups',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('groups', '60/min'),
    validate('json', createGroupBody, { optional: true }),
    async (c) => c.json(await createGroup(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c)), 201),
  )
  .post(
    '/:cid/groups/auto',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('groups-bulk', '10/min'),
    validate('json', autoGroupBody),
    async (c) => c.json(await autoGroups(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c))),
  )
  .delete(
    '/:cid/groups',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('groups-bulk', '10/min'),
    noBody(),
    async (c) => {
      await disbandAll(c.env, getCourse(c).courseId, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  );

const gidParam = z.object({ gid: uuid });
const byGroup = requireCourseRole(STAFF, { resource: 'groups', id: (c) => c.req.param('gid') });

export const groupRoutes = new Hono<AppEnv>()
  .patch(
    '/:gid',
    requireAuth(),
    validate('param', gidParam),
    byGroup,
    platformRateLimit('groups', '60/min'),
    validate('json', updateGroupBody),
    async (c) =>
      c.json(
        await updateGroup(c.env, getCourse(c).courseId, c.req.valid('param').gid, getAuth(c).userId, c.req.valid('json'), requestMeta(c)),
      ),
  )
  .delete('/:gid', requireAuth(), validate('param', gidParam), byGroup, platformRateLimit('groups', '60/min'), noBody(), async (c) => {
    await deleteGroup(c.env, getCourse(c).courseId, c.req.valid('param').gid, getAuth(c).userId, requestMeta(c));
    return c.body(null, 204);
  })
  .put(
    '/:gid/members',
    requireAuth(),
    validate('param', gidParam),
    byGroup,
    platformRateLimit('groups', '60/min'),
    validate('json', groupMembersBody),
    async (c) =>
      c.json(
        await setGroupMembers(
          c.env,
          getCourse(c).courseId,
          c.req.valid('param').gid,
          getAuth(c).userId,
          c.req.valid('json').user_ids,
          requestMeta(c),
        ),
      ),
  );

export const rosterImportRoutes = new Hono<AppEnv>()
  .post(
    '/:iid/commit',
    requireAuth(),
    validate('param', params.iid),
    requireCourseRole(STAFF, (c) => rosterImportCourseId(c.env, c.req.param('iid') ?? '')),
    platformRateLimit('roster-import', '10/min'),
    noBody(),
    async (c) => c.json(await commitImport(c.env, c.req.valid('param').iid, getAuth(c).userId, requestMeta(c))),
  )
  .post(
    '/:iid/confirm-numbers',
    requireAuth(),
    validate('param', params.iid),
    requireCourseRole(STAFF, (c) => rosterImportCourseId(c.env, c.req.param('iid') ?? '')),
    requireActiveCourse(),
    platformRateLimit('roster-import', '10/min'),
    validate('json', confirmNumbersBody),
    async (c) =>
      c.json(await commitMatch(c.env, c.req.valid('param').iid, getAuth(c).userId, c.req.valid('json').user_ids, requestMeta(c))),
  );
