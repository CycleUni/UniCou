/** /api/v1/me (C-AUTH-03, S-AUTH-02, C-AUTH-05) and the home summary (SDD §22.10). Push tokens arrive with M5-B10. */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { getAuth, requireAuth } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { updateMeBody } from '../schemas/auth';
import { updateProfile } from '../services/accounts/profile';
import { findUserById, toMe } from '../services/accounts/users';
import { homeSummary } from '../services/home/home';

export const meRoutes = new Hono<AppEnv>()
  .get('/', requireAuth(), async (c) => {
    const user = await findUserById(c.env, getAuth(c).userId);
    if (user === null) throw new AppError('common.errUnauthorized');
    c.header('Cache-Control', 'private, no-store');
    return c.json(toMe(user));
  })

  // Home page summary (SDD §22.10). Fans out to CourseLive for `done`, hence a per-user limit on top of R.
  .get('/home', requireAuth(), platformRateLimit('me-home', '120/min'), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await homeSummary(c.env, getAuth(c).userId));
  })

  .patch('/', requireAuth(), platformRateLimit('me-update', '30/min'), validate('json', updateMeBody), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await updateProfile(c.env, getAuth(c).userId, c.req.valid('json')));
  });
