/** /api/v1/me/passkeys and /me/second-factor (SDD §22.16): register passkeys and pass the second step. */
import type { AuthenticationResponseJSON, RegistrationResponseJSON } from '@simplewebauthn/server';
import { type Context, Hono } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import { getOriginConfig, isAllowedOrigin } from '../lib/origins';
import { getAuth, requireAuth, requireRecentSignIn, signedInWith } from '../middleware/auth';
import { localAccountsOnly } from '../middleware/localAccounts';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { findUserById } from '../services/accounts/users';
import { uniauthEnabled } from '../services/accounts/uniauth';
import {
  uniauthDeletePasskey,
  uniauthListPasskeys,
  uniauthPasskeyRegistrationOptions,
  uniauthRenamePasskey,
  uniauthVerifyPasskeyRegistration,
} from '../services/accounts/uniauthPasskeys';
import {
  deletePasskey,
  passkeysRead,
  registrationOptions,
  renamePasskey,
  secondFactorOptions,
  verifyRegistration,
  verifySecondFactor,
  type RelyingParty,
} from '../services/accounts/passkeys';
import { AppError } from '../lib/errors';
import { requestMeta } from './helpers';

/** The page's origin: the Origin header when it is allowed (the Admin dev server), else this request's own. */
function relyingParty(c: Context<AppEnv>): RelyingParty {
  const cfg = getOriginConfig(c.env);
  const header = c.req.header('Origin');
  const origin = header && !(cfg instanceof Error) && isAllowedOrigin(header, c.req.raw, cfg) ? header : new URL(c.req.url).origin;
  return { rpID: new URL(origin).hostname, origin };
}

// The browser's WebAuthn JSON is checked by the verifier; here only its shape and size.
const webauthnJson = z.record(z.string(), z.unknown()).refine((v) => JSON.stringify(v).length <= 16_384, 'common.validation.invalid_type');
const registerBody = z.object({
  challenge_id: z.string().min(1).max(64),
  response: webauthnJson,
  name: z.string().trim().max(60).optional(),
});
const verifyBody = z.object({ challenge_id: z.string().min(1).max(64), response: webauthnJson });
const renameBody = z.object({ name: z.string().trim().min(1).max(60) });
const idParam = z.object({ id: z.string().min(1).max(512) });

/** Nothing to read here with AUTH_BACKEND=uniauth: UniAuth keeps them. */
const signedInPasskeys = signedInWith((db, userId, c) => (uniauthEnabled(c.env) ? undefined : passkeysRead(db, userId)));

export const passkeyRoutes = new Hono<AppEnv>()
  .use('*', async (c, next) => {
    await next();
    c.header('Cache-Control', 'private, no-store');
  })
  .get('/passkeys', signedInPasskeys.guard, async (c) =>
    c.json({ results: uniauthEnabled(c.env) ? await uniauthListPasskeys(c, getAuth(c).userId) : signedInPasskeys.of(c) }),
  )
  // AUTH_BACKEND=uniauth: the passkeys are kept at UniAuth (like UniBooks) and these routes proxy to it. The second step
  // below stays refused there: a UniCou passkey must not pass the admin gate, only the CycleUni sign-in does.
  .post('/passkeys/register/options', requireAuth(), requireRecentSignIn(), platformRateLimit('passkey', '10/min'), noBody(), async (c) => {
    if (uniauthEnabled(c.env)) return c.json(await uniauthPasskeyRegistrationOptions(c, getAuth(c).userId));
    const user = await findUserById(c.env, getAuth(c).userId);
    if (user === null) throw new AppError('common.errUnauthorized');
    return c.json(await registrationOptions(c.env, relyingParty(c), { id: user.id, email: user.email, displayName: user.display_name }));
  })
  .post(
    '/passkeys/register/verify',
    requireAuth(),
    requireRecentSignIn(),
    platformRateLimit('passkey', '10/min'),
    validate('json', registerBody),
    async (c) => {
      const body = c.req.valid('json');
      if (uniauthEnabled(c.env)) {
        const user = await findUserById(c.env, getAuth(c).userId);
        if (user === null) throw new AppError('common.errUnauthorized');
        return c.json(await uniauthVerifyPasskeyRegistration(c, user.id, body, user.locale), 201);
      }
      const res = await verifyRegistration(
        c.env,
        relyingParty(c),
        getAuth(c).userId,
        { challenge_id: body.challenge_id, response: body.response as unknown as RegistrationResponseJSON, name: body.name },
        requestMeta(c),
      );
      return c.json(res, 201);
    },
  )
  .patch(
    '/passkeys/:id',
    requireAuth(),
    requireRecentSignIn(),
    platformRateLimit('passkey', '10/min'),
    validate('param', idParam),
    validate('json', renameBody),
    async (c) => {
      const a = getAuth(c);
      const { id } = c.req.valid('param');
      const { name } = c.req.valid('json');
      return c.json(
        uniauthEnabled(c.env)
          ? await uniauthRenamePasskey(c, a.userId, id, name)
          : await renamePasskey(c.env, a.userId, id, name, requestMeta(c)),
      );
    },
  )
  .delete(
    '/passkeys/:id',
    requireAuth(),
    requireRecentSignIn(),
    platformRateLimit('passkey', '10/min'),
    validate('param', idParam),
    noBody(),
    async (c) => {
      const a = getAuth(c);
      if (uniauthEnabled(c.env)) {
        await uniauthDeletePasskey(c, a.userId, c.req.valid('param').id);
        return c.body(null, 204);
      }
      await deletePasskey(c.env, { id: a.userId, role: a.role }, c.req.valid('param').id, requestMeta(c));
      return c.body(null, 204);
    },
  )
  .post('/second-factor/options', requireAuth(), localAccountsOnly(), platformRateLimit('passkey', '10/min'), noBody(), async (c) =>
    c.json(await secondFactorOptions(c.env, relyingParty(c), getAuth(c).userId)),
  )
  .post(
    '/second-factor/verify',
    requireAuth(),
    localAccountsOnly(),
    platformRateLimit('passkey', '10/min'),
    validate('json', verifyBody),
    async (c) => {
      const a = getAuth(c);
      const body = c.req.valid('json');
      return c.json(
        await verifySecondFactor(
          c.env,
          relyingParty(c),
          { userId: a.userId, familyId: a.family },
          { challenge_id: body.challenge_id, response: body.response as unknown as AuthenticationResponseJSON },
          requestMeta(c),
        ),
      );
    },
  );
