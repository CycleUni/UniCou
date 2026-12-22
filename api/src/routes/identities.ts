/** /api/v1/me/identities (SDD §22.15): the sign-in methods an account can confirm itself with. */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { signInMethods } from '../services/accounts/linking';
import { uniauthEnabled, uniauthSignInMethods } from '../services/accounts/uniauth';

// Linking and unlinking methods is not offered: identity management belongs to UniAuth, and in local mode a
// method is attached by signing in with it. This read stays because re-authentication needs to know which
// methods to offer ("confirm it is you"); with AUTH_BACKEND=uniauth they are UniAuth's.
export const identityRoutes = new Hono<AppEnv>()
  .use('*', async (c, next) => {
    await next();
    c.header('Cache-Control', 'private, no-store');
  })
  .get('/identities', requireAuth(), async (c) => {
    const methods = uniauthEnabled(c.env) ? uniauthSignInMethods : signInMethods;
    return c.json(await methods(c.env, getAuth(c).userId));
  });
