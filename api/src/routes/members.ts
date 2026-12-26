/** /api/v1/courses/{cid}/members, /roster-imports, /groups (SDD §9.2, roster and groups). TAs arrive with M5-B02. */
import { Hono, type Context } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { readCappedText } from '../lib/body';
import { AppError } from '../lib/errors';
import { BODY_LIMITS } from '../lib/limits';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { getCourse, isStaff, MEMBER, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { issuesToFields, noBody, validate, validationError } from '../middleware/validate';
import { params, uuid } from '../schemas/common';
import {
  addMemberBody,
  autoGroupBody,
  createGroupBody,
  groupLayoutBody,
  groupMembersBody,
  listMembersQuery,
  reorderBody,
  confirmNumbersBody,
  restoreMemberBody,
  rosterImportBody,
  rosterImportQuery,
  rosterTemplateQuery,
  saveRosterBody,
  settleStudentNoBody,
  updateGroupBody,
  updateMemberBody,
} from '../schemas/roster';
import {
  autoGroups,
  createGroup,
  deleteGroup,
  disbandAll,
  groupLayout,
  groupsRead,
  listGroups,
  setGroupLayout,
  setGroupMembers,
  updateGroup,
} from '../services/roster/groups';
import { type ImportSource, rosterTemplate } from '../services/roster/importParse';
import { commitMatch } from '../services/roster/matchImport';
import { rosterImportCourseId } from '../services/courses/membership';
import { renewCourseInvites } from '../services/roster/invites';
import {
  addMember,
  commitImport,
  leaveCourse,
  membersRead,
  previewRoster,
  removeMember,
  reorderMembers,
  setMemberStudentNo,
} from '../services/roster/roster';
import { freezeRoster, freezeStateRead, listRosterDiffs, rosterDiffsRead, setAuditing, unfreezeRoster } from '../services/roster/enrolment';
import { memberOf, restoreMember, seatOrder } from '../services/roster/restore';
import { deleteSavedRoster, savedRosterRead, saveRoster } from '../services/roster/savedRoster';
import { requestMeta } from './helpers';

/**
 * Accepts `text/csv` (raw file; `?email_domain=` optional) or JSON `{rows | csv | paste | saved, match?, email_domain?}`; both capped
 * at ROSTER_IMPORT_BODY_MAX. Other files are converted in the browser and arrive as `rows` (SDD §22.87).
 */
async function readImportBody(c: Context<AppEnv>): Promise<ImportSource & { saved?: true | undefined }> {
  const ct = c.req.header('content-type') ?? '';
  const text = await readCappedText(c.req.raw, BODY_LIMITS.rosterImport);
  if (/^text\/(csv|plain)\b/i.test(ct)) {
    const q = rosterImportQuery.safeParse(c.req.query());
    if (!q.success) throw validationError(issuesToFields(q.error.issues));
    return { csv: text, email_domain: q.data.email_domain };
  }
  if (/^application\/json\b/i.test(ct)) {
    let parsed: unknown;
    try {
      parsed = JSON.parse(text);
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

// A query that does not parse is refused by the route's own validation.
const signedInMembers = signedInWith((db, _userId, c) => {
  const q = listMembersQuery.safeParse(c.req.query());
  return q.success ? membersRead(db, c.req.param('cid') ?? '', q.data) : undefined;
});
const signedInDiffs = signedInWith((db, _userId, c) => rosterDiffsRead(db, c.req.param('cid') ?? ''));
const signedInFreeze = signedInWith((db, _userId, c) => freezeStateRead(db, c.req.param('cid') ?? ''));
const signedInSaved = signedInWith((db, _userId, c) => savedRosterRead(db, c.req.param('cid') ?? ''));
const signedInGroups = signedInWith((db, userId, c) => groupsRead(db, c.req.param('cid') ?? '', userId));

export const memberRoutes = new Hono<AppEnv>()
  .get(
    '/:cid/members',
    signedInMembers.guard,
    validate('param', params.cid),
    requireCourseRole(STAFF),
    validate('query', listMembersQuery),
    (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(signedInMembers.of(c)(getAuth(c).locale));
    },
  )

  .get('/:cid/members/order', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await seatOrder(c.env, getCourse(c).courseId));
  })
  .get('/:cid/members/:uid', requireAuth(), validate('param', params.cidUid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await memberOf(c.env, getCourse(c).courseId, c.req.valid('param').uid));
  })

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

  // Back as they were, within 30 days (SDD §22.12). A TA or co-teacher: teachers of the course only, like adding them.
  .post(
    '/:cid/members/:uid/restore',
    requireAuth(),
    validate('param', params.cidUid),
    requireCourseRole(STAFF),
    platformRateLimit('members', '60/min'),
    validate('json', restoreMemberBody, { optional: true }),
    async (c) => {
      const course = getCourse(c);
      const actor = { id: getAuth(c).userId, role: course.role };
      const { uid } = c.req.valid('param');
      return c.json(await restoreMember(c.env, course.courseId, actor, uid, c.req.valid('json').group_id ?? null, requestMeta(c)));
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
  .get('/:cid/roster-diffs', signedInDiffs.guard, validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listRosterDiffs(c.env, getCourse(c).courseId, signedInDiffs.of(c)));
  })
  .get('/:cid/roster-freeze', signedInFreeze.guard, validate('param', params.cid), requireCourseRole(STAFF), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(signedInFreeze.of(c));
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

  .get(
    '/:cid/roster-imports/template',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    validate('query', rosterTemplateQuery),
    (c) => {
      const q = c.req.valid('query');
      const t = rosterTemplate(q.format, q.kind, q.lang);
      c.header('Content-Type', t.type);
      c.header('Content-Disposition', `attachment; filename="${t.name}"`);
      c.header('Cache-Control', 'private, max-age=3600');
      return c.body(typeof t.body === 'string' ? t.body : (t.body.buffer as ArrayBuffer));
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

  // The class list staff kept (22.89): only how many are on it, never who.
  .get('/:cid/roster-list', signedInSaved.guard, validate('param', params.cid), requireCourseRole(STAFF), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(signedInSaved.of(c));
  })
  .put(
    '/:cid/roster-list',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('roster-import', '10/min'),
    validate('json', saveRosterBody, { limit: 'rosterImport' }),
    async (c) => {
      await saveRoster(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json').rows, requestMeta(c));
      return c.body(null, 204);
    },
  )
  .delete(
    '/:cid/roster-list',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('roster-import', '10/min'),
    noBody(),
    async (c) => {
      await deleteSavedRoster(c.env, getCourse(c).courseId, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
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
  .get('/:cid/groups', signedInGroups.guard, validate('param', params.cid), requireCourseRole(MEMBER), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(listGroups(signedInGroups.of(c), { staff: isStaff(getCourse(c).role), locale: getAuth(c).locale }));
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
  .get('/:cid/groups/layout', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await groupLayout(c.env, getCourse(c).courseId));
  })
  .put(
    '/:cid/groups/layout',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('groups-bulk', '10/min'),
    validate('json', groupLayoutBody),
    async (c) => c.json(await setGroupLayout(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json').groups, requestMeta(c))),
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
