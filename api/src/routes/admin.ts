/**
 * /api/v1/admin/* (SDD §9.2, docs/04-admin.md). Global admins only (platform + school scope); no course permissions implied.
 * Audit is platform-only; user edits by school admins are restricted in services/admin/users.ts.
 */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { type AuthContext, getAuth, requireAuth, requireGlobalRole, requirePlatformAdmin, requireRecentSignIn } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import {
  activeUsersQuery,
  auditQuery,
  listCoursesQuery,
  listUsersQuery,
  patchCourseBody,
  retentionQuery,
  statsPeriodQuery,
  updateUserBody,
} from '../schemas/admin';
import { params } from '../schemas/common';
import { AppError } from '../lib/errors';
import { putPeriodsBody } from '../schemas/periods';
import { createSchoolBody, updateSchoolBody } from '../schemas/schools';
import { getAdminCourse, listAdminCourses, setAdminCourseArchived } from '../services/admin/courses';
import { activeUserAnalytics } from '../services/admin/activity';
import { adminOverview } from '../services/admin/overview';
import { engagement, retention, type StatsScope, timeseries } from '../services/admin/platformStats';
import { listAudit, listUsers, updateUser } from '../services/admin/users';
import { getDefaultPeriods, getSchoolPeriods, setDefaultPeriods, setSchoolPeriods } from '../services/periods/periods';
import { createSchool, deleteSchool, listAdminSchools, renameSchool } from '../services/schools/schools';
import { requireSecondFactor } from '../middleware/secondFactor';
import { requestMeta } from './helpers';

/** Platform admins reach every school; a school admin only the one they belong to (403 admin.errNoSchool without one). */
function assertSchoolAccess(auth: AuthContext, schoolId: string): void {
  if (auth.adminScope === 'platform') return;
  if (auth.schoolId === null) throw new AppError('admin.errNoSchool');
  if (auth.schoolId !== schoolId) throw new AppError('admin.errForbiddenTarget');
}

/** Statistics scope: a school admin always sees their own school; a platform admin the platform or `school_id`. */
function statsScope(auth: AuthContext, schoolId: string | undefined): StatsScope {
  if (auth.adminScope === 'platform') return { schoolId: schoolId ?? null };
  if (auth.schoolId === null) throw new AppError('admin.errNoSchool');
  if (schoolId !== undefined && schoolId !== auth.schoolId) throw new AppError('admin.errForbiddenTarget');
  return { schoolId: auth.schoolId };
}

export const adminRoutes = new Hono<AppEnv>()
  // SDD §22.16: admins pass a passkey once per sign-in session (and must register one when ADMIN_PASSKEY_REQUIRED=1).
  .use('*', requireAuth(), requireGlobalRole('admin'), requireSecondFactor())
  .get('/overview', async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await adminOverview(c.env));
  })
  // Statistics (docs/04-admin.md §4.4; modelled on UniBooks' admin stats). Aggregates only.
  .get('/stats/active-users', validate('query', activeUsersQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    return c.json(await activeUserAnalytics(c.env, { schoolId: statsScope(getAuth(c), q.school_id).schoolId, days: q.days }));
  })
  .get('/stats/timeseries', platformRateLimit('admin-stats', '60/min'), validate('query', statsPeriodQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    return c.json(await timeseries(c.env, statsScope(getAuth(c), q.school_id), q.days));
  })
  .get('/stats/engagement', platformRateLimit('admin-stats', '60/min'), validate('query', statsPeriodQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    return c.json(await engagement(c.env, statsScope(getAuth(c), q.school_id), q.days));
  })
  .get('/stats/retention', platformRateLimit('admin-stats', '60/min'), validate('query', retentionQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    return c.json(await retention(c.env, statsScope(getAuth(c), q.school_id), q.terms, q.role));
  })
  .get('/users', validate('query', listUsersQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listUsers(c.env, c.req.valid('query')));
  })
  .patch(
    '/users/:uid',
    validate('param', params.uid),
    requireRecentSignIn(),
    platformRateLimit('admin-users', '30/min'),
    validate('json', updateUserBody),
    async (c) =>
      c.json(
        await updateUser(
          c.env,
          { id: getAuth(c).userId, scope: getAuth(c).adminScope },
          c.req.valid('param').uid,
          c.req.valid('json'),
          requestMeta(c),
        ),
      ),
  )
  .get('/courses', validate('query', listCoursesQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listAdminCourses(c.env, c.req.valid('query')));
  })
  .get('/courses/:cid', validate('param', params.cid), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getAdminCourse(c.env, c.req.valid('param').cid));
  })
  .patch(
    '/courses/:cid',
    validate('param', params.cid),
    requireRecentSignIn(),
    platformRateLimit('admin-courses', '30/min'),
    validate('json', patchCourseBody),
    async (c) =>
      c.json(
        await setAdminCourseArchived(c.env, c.req.valid('param').cid, c.req.valid('json').archived, getAuth(c).userId, requestMeta(c)),
      ),
  )
  .get('/audit', requirePlatformAdmin(), validate('query', auditQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listAudit(c.env, c.req.valid('query')));
  })
  // Schools (docs/04-admin.md §4.3): the list is platform-managed; a school admin sees only their own.
  .get('/schools', async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const a = getAuth(c);
    if (a.adminScope === 'platform') return c.json({ results: await listAdminSchools(c.env) });
    return c.json({ results: a.schoolId === null ? [] : await listAdminSchools(c.env, a.schoolId) });
  })
  .post(
    '/schools',
    requirePlatformAdmin(),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', createSchoolBody),
    async (c) => c.json(await createSchool(c.env, getAuth(c).userId, c.req.valid('json').name, requestMeta(c)), 201),
  )
  .patch(
    '/schools/:schoolId',
    requirePlatformAdmin(),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', updateSchoolBody),
    async (c) =>
      c.json(await renameSchool(c.env, getAuth(c).userId, c.req.valid('param').schoolId, c.req.valid('json').name, requestMeta(c))),
  )
  .delete(
    '/schools/:schoolId',
    requirePlatformAdmin(),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    noBody(),
    async (c) => {
      await deleteSchool(c.env, getAuth(c).userId, c.req.valid('param').schoolId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  // One school's class-period table; DELETE falls back to the platform default.
  .get('/schools/:schoolId/periods', validate('param', params.schoolId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const { schoolId } = c.req.valid('param');
    assertSchoolAccess(getAuth(c), schoolId);
    const res = await getSchoolPeriods(c.env, schoolId);
    if (res === null) throw new AppError('common.errNotFound');
    return c.json(res);
  })
  .put(
    '/schools/:schoolId/periods',
    validate('param', params.schoolId),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', putPeriodsBody),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const { schoolId } = c.req.valid('param');
      assertSchoolAccess(getAuth(c), schoolId);
      const res = await setSchoolPeriods(c.env, schoolId, getAuth(c).userId, c.req.valid('json').periods, requestMeta(c));
      if (res === null) throw new AppError('common.errNotFound');
      return c.json(res);
    },
  )
  .delete(
    '/schools/:schoolId/periods',
    validate('param', params.schoolId),
    platformRateLimit('admin-settings', '30/min'),
    noBody(),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const { schoolId } = c.req.valid('param');
      assertSchoolAccess(getAuth(c), schoolId);
      const res = await setSchoolPeriods(c.env, schoolId, getAuth(c).userId, null, requestMeta(c));
      if (res === null) throw new AppError('common.errNotFound');
      return c.json(res);
    },
  )
  // Platform default class-period table (SDD §22.10), platform admins only; DELETE falls back to the built-in table.
  .get('/settings/periods', requirePlatformAdmin(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getDefaultPeriods(c.env));
  })
  .put(
    '/settings/periods',
    requirePlatformAdmin(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', putPeriodsBody),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await setDefaultPeriods(c.env, getAuth(c).userId, c.req.valid('json').periods, requestMeta(c)));
    },
  )
  .delete('/settings/periods', requirePlatformAdmin(), platformRateLimit('admin-settings', '30/min'), noBody(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await setDefaultPeriods(c.env, getAuth(c).userId, null, requestMeta(c)));
  });
