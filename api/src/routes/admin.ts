/** /api/v1/admin/* (SDD §9.2 平台管理). Global admin only; no course permissions implied. */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, requireGlobalRole, requireRecentSignIn } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { auditQuery, listUsersQuery, updateUserBody } from '../schemas/admin';
import { params } from '../schemas/common';
import { putPeriodsBody } from '../schemas/periods';
import { listAudit, listUsers, updateUser } from '../services/admin/users';
import { getSchoolPeriods, setSchoolPeriods } from '../services/periods/periods';
import { requestMeta } from './helpers';

export const adminRoutes = new Hono<AppEnv>()
  .use('*', requireAuth(), requireGlobalRole('admin'))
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
    async (c) => c.json(await updateUser(c.env, getAuth(c).userId, c.req.valid('param').uid, c.req.valid('json'), requestMeta(c))),
  )
  .get('/audit', validate('query', auditQuery), async (c) => {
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
