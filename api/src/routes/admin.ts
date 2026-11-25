/**
 * /api/v1/admin/* (SDD §9.2, docs/04-admin.md). Global admins only (platform + school scope); no course permissions implied.
 * Audit is platform-only; user edits by school admins are restricted in services/admin/users.ts.
 */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, requireGlobalRole, requirePlatformAdmin, requireRecentSignIn } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { auditQuery, listCoursesQuery, listUsersQuery, patchCourseBody, updateUserBody } from '../schemas/admin';
import { params } from '../schemas/common';
import { putPeriodsBody } from '../schemas/periods';
import { getAdminCourse, listAdminCourses, setAdminCourseArchived } from '../services/admin/courses';
import { adminOverview } from '../services/admin/overview';
import { listAudit, listUsers, updateUser } from '../services/admin/users';
import { getSchoolPeriods, setSchoolPeriods } from '../services/periods/periods';
import { requestMeta } from './helpers';

export const adminRoutes = new Hono<AppEnv>()
  .use('*', requireAuth(), requireGlobalRole('admin'))
  .get('/overview', async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await adminOverview(c.env));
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
  // School default class-period table (SDD §22.10); DELETE falls back to the built-in table.
  .get('/settings/periods', async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getSchoolPeriods(c.env));
  })
  .put('/settings/periods', platformRateLimit('admin-settings', '30/min'), validate('json', putPeriodsBody), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await setSchoolPeriods(c.env, getAuth(c).userId, c.req.valid('json').periods, requestMeta(c)));
  })
  .delete('/settings/periods', platformRateLimit('admin-settings', '30/min'), noBody(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await setSchoolPeriods(c.env, getAuth(c).userId, null, requestMeta(c)));
  });
