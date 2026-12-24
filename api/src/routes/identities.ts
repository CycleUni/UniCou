/** /api/v1/me/identities (SDD §22.15): the sign-in methods an account can confirm itself with. */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, signedInWith } from '../middleware/auth';
import { signInMethodsRead } from '../services/accounts/linking';
import { uniauthEnabled, uniauthSignInMethods } from '../services/accounts/uniauth';

/** Nothing to read here with AUTH_BACKEND=uniauth: UniAuth keeps them. */
const signedInMethods = signedInWith((db, userId, c) => (uniauthEnabled(c.env) ? undefined : signInMethodsRead(db, userId)));

// Linking and unlinking methods is not offered: identity management belongs to UniAuth, and in local mode a
// method is attached by signing in with it. This read stays because re-authentication needs to know which
// methods to offer ("confirm it is you"); with AUTH_BACKEND=uniauth they are UniAuth's.
export const identityRoutes = new Hono<AppEnv>()
  .use('*', async (c, next) => {
    await next();
    c.header('Cache-Control', 'private, no-store');
  })
  .get('/identities', signedInMethods.guard, async (c) =>
    c.json(uniauthEnabled(c.env) ? await uniauthSignInMethods(c.env, getAuth(c).userId) : signedInMethods.of(c)),
  );
