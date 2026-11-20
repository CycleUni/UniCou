/** /api/v1/me (C-AUTH-03). PATCH /me and push tokens arrive with v1.1 (M5-B01, M5-B10). */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { getAuth, requireAuth } from '../middleware/auth';
import { findUserById, toMe } from '../services/accounts/users';

export const meRoutes = new Hono<AppEnv>().get('/', requireAuth(), async (c) => {
  const user = await findUserById(c.env, getAuth(c).userId);
  if (user === null) throw new AppError('common.errUnauthorized');
  c.header('Cache-Control', 'private, no-store');
  return c.json(toMe(user));
});
