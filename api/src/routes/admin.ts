/** /api/v1/admin/* (SDD §9.2 平台管理). Global admin only; no course permissions implied. */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, requireGlobalRole, requireRecentSignIn } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { auditQuery, listUsersQuery, updateUserBody } from '../schemas/admin';
import { params } from '../schemas/common';
import { listAudit, listUsers, updateUser } from '../services/admin/users';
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
  });
