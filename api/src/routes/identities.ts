/** /api/v1/me/identities and /me/merge (SDD §22.15): sign-in methods and account merging. */
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, requireRecentSignIn } from '../middleware/auth';
import { localAccountsOnly } from '../middleware/localAccounts';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { email, rawNonce } from '../schemas/common';
import { linkApple, linkGoogle, linkPasswordAccount, mergeAccounts, signInMethods, unlinkIdentity } from '../services/accounts/linking';
import { uniauthEnabled, uniauthSignInMethods } from '../services/accounts/uniauth';
import { requestMeta } from './helpers';

const credentialBody = z.object({
  credential: z.string().min(20, 'auth.validation.invalidToken').max(8192, 'auth.validation.invalidToken'),
  /** The raw nonce whose SHA-256 the provider signed into the token (services/accounts/nonce.ts). */
  nonce: rawNonce.optional(),
});
const passwordAccountBody = z.object({ email, password: z.string().min(1, 'auth.validation.passwordRequired').max(256) });
const providerParam = z.object({ provider: z.enum(['google', 'apple', 'sso'], 'common.validation.invalid_value') });
const mergeBody = z.object({ merge_token: z.string().min(20).max(4096) });

export const identityRoutes = new Hono<AppEnv>()
  .use('*', async (c, next) => {
    await next();
    c.header('Cache-Control', 'private, no-store');
  })
  // AUTH_BACKEND=uniauth: UniAuth's sign-in methods (the app needs them to offer "confirm it is you").
  .get('/identities', requireAuth(), async (c) => {
    const methods = uniauthEnabled(c.env) ? uniauthSignInMethods : signInMethods;
    return c.json(await methods(c.env, getAuth(c).userId));
  })
  // Linking needs a recent sign-in, like other account-level changes.
  .post(
    '/identities/google',
    requireAuth(),
    localAccountsOnly(),
    requireRecentSignIn(),
    platformRateLimit('identity-link', '10/min'),
    validate('json', credentialBody),
    async (c) => {
      const body = c.req.valid('json');
      return c.json(await linkGoogle(c.env, getAuth(c).userId, body.credential, body.nonce));
    },
  )
  .post(
    '/identities/apple',
    requireAuth(),
    localAccountsOnly(),
    requireRecentSignIn(),
    platformRateLimit('identity-link', '10/min'),
    validate('json', credentialBody),
    async (c) => {
      const body = c.req.valid('json');
      return c.json(await linkApple(c.env, getAuth(c).userId, body.credential, body.nonce));
    },
  )
  // School SSO stand-in: another e-mail/password account (until school SSO exists).
  .post(
    '/identities/sso',
    requireAuth(),
    localAccountsOnly(),
    requireRecentSignIn(),
    platformRateLimit('identity-link', '10/min'),
    validate('json', passwordAccountBody),
    async (c) => c.json(await linkPasswordAccount(c.env, getAuth(c).userId, c.req.valid('json'))),
  )
  .delete(
    '/identities/:provider',
    requireAuth(),
    localAccountsOnly(),
    requireRecentSignIn(),
    platformRateLimit('me-update', '30/min'),
    validate('param', providerParam),
    noBody(),
    async (c) => {
      await unlinkIdentity(c.env, getAuth(c).userId, c.req.valid('param').provider);
      return c.body(null, 204);
    },
  )
  .post(
    '/merge',
    requireAuth(),
    localAccountsOnly(),
    requireRecentSignIn(),
    platformRateLimit('identity-link', '10/min'),
    validate('json', mergeBody),
    async (c) => c.json(await mergeAccounts(c.env, getAuth(c).userId, c.req.valid('json').merge_token, requestMeta(c))),
  );
