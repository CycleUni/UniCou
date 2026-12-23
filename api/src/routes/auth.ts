/** /api/v1/auth/* (SDD §9.2, accounts). */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { JwtError, verifyJwtSignature } from '../lib/jwt';
import { clearWebSession, COOKIE_REFRESH, cookieValues } from '../lib/session';
import { verifyTurnstile } from '../lib/turnstile';
import { getAuth, requireAuth, requireRecentSignIn } from '../middleware/auth';
import { bindingLimit, clientIp, ipRateLimit, platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import {
  appleSignInBody,
  googleSignInBody,
  loginBody,
  logoutBody,
  passkeySignInBody,
  reauthBody,
  rebindBody,
  refreshBody,
  uniauthExchangeBody,
} from '../schemas/auth';
import {
  appleSignIn,
  googleSignIn,
  login,
  logoutAll,
  passkeySignIn,
  passkeySignInOptions,
  reauthenticate,
  rebindIdentity,
  uniauthCodeSignIn,
} from '../services/accounts/auth';
import { type RefreshExtra, revokeByRefreshToken, revokeFamily, rotateRefresh } from '../services/accounts/sessions';
import { uniauthEnabled } from '../services/accounts/uniauth';
import { normaliseEmail } from '../services/accounts/users';
import { assertClientAllowed, originAllowed, requestMeta, sessionResponse } from './helpers';

type Ctx = Parameters<typeof clientIp>[0];
const byIp = (c: Ctx) => `ip:${clientIp(c)}`;

/**
 * /auth/refresh limit, decided before any D1 read. A token whose signature checks out (expired or not) is counted
 * per refresh family: a campus shares ~4 egress IPs, and every student refreshes at 08:10. Anything else (forged,
 * malformed, old SECRET_KEY) cannot be attributed and falls back to the per-IP ceiling POLICY.AUTH_IP_LIMIT. Both are
 * bindings, so a flood of forged tokens never reaches a Durable Object.
 */
async function refreshThrottle(c: Ctx, token: string): Promise<void> {
  let fam: unknown;
  try {
    fam = (await verifyJwtSignature<RefreshExtra>(c.env.SECRET_KEY, 'refresh', token)).fam;
  } catch (e) {
    if (!(e instanceof JwtError)) throw e;
  }
  if (typeof fam === 'string' && fam !== '') return bindingLimit(c.env, '30/min', `refresh:fam:${fam}`);
  return bindingLimit(c.env, '6000/min', `refresh:${byIp(c)}`);
}

/**
 * E-mail is not sent (for now): no self-registration, e-mail verification, activation link or password reset. Accounts
 * come from Google / Apple sign-in (which also claims a pending roster / TA invitation, see providerSignIn).
 */
export const authRoutes = new Hono<AppEnv>()
  .post('/login', ipRateLimit('login', '6000/min'), validate('json', loginBody), async (c) => {
    const body = c.req.valid('json');
    // Per (e-mail, IP): per e-mail alone, anyone could keep a known address from signing in. A binding, like the
    // per-IP ceiling, so only requests that then pass Turnstile reach the failure counter (a DO) in login().
    await bindingLimit(c.env, '10/min', `login-account:${normaliseEmail(body.email)}|${clientIp(c)}`);
    assertClientAllowed(c, body.client);
    // UniAuth verifies the (single-use) token itself.
    if (!uniauthEnabled(c.env)) await verifyTurnstile(c.env, body.turnstile_token, c.req.header('CF-Connecting-IP'));
    const { session, user } = await login(
      c.env,
      {
        email: body.email,
        password: body.password,
        client: body.client,
        deviceLabel: body.device_label,
        ip: clientIp(c),
        turnstileToken: body.turnstile_token,
      },
      requestMeta(c),
    );
    return sessionResponse(c, session, user);
  })

  // Google sign-in (UniBooks' design): verified Google ID token → session; creates or links the account.
  .post('/google', ipRateLimit('login', '6000/min'), validate('json', googleSignInBody), async (c) => {
    const body = c.req.valid('json');
    assertClientAllowed(c, body.client);
    const { session, user, created } = await googleSignIn(
      c.env,
      {
        credential: body.credential,
        nonce: body.nonce,
        client: body.client,
        deviceLabel: body.device_label,
        createAccount: body.create_account,
      },
      requestMeta(c),
    );
    return sessionResponse(c, session, user, created ? 201 : 200);
  })

  // Sign in with Apple (SDD §22.15), like Google: verified identity token → session; creates or links the account.
  .post('/apple', ipRateLimit('login', '6000/min'), validate('json', appleSignInBody), async (c) => {
    const body = c.req.valid('json');
    assertClientAllowed(c, body.client);
    const { session, user, created } = await appleSignIn(
      c.env,
      {
        credential: body.credential,
        nonce: body.nonce,
        name: body.name,
        givenName: body.given_name,
        familyName: body.family_name,
        client: body.client,
        deviceLabel: body.device_label,
        createAccount: body.create_account,
      },
      requestMeta(c),
    );
    return sessionResponse(c, session, user, created ? 201 : 200);
  })

  // A Google / Apple sign-in hit an account linked to another identity of that provider (409 with rebind_token): the
  // user proves the account with one of its current methods, the identity is replaced, and a session starts.
  .post('/rebind', ipRateLimit('login', '6000/min'), validate('json', rebindBody), async (c) => {
    const body = c.req.valid('json');
    assertClientAllowed(c, body.client);
    const { session, user } = await rebindIdentity(
      c.env,
      { token: body.rebind_token, proof: body.proof, client: body.client, deviceLabel: body.device_label },
      requestMeta(c),
    );
    return sessionResponse(c, session, user);
  })

  // AUTH_BACKEND=uniauth: sign in with the code from CycleUni's own sign-in page (the admin console, for its passkey).
  .post('/uniauth/exchange', ipRateLimit('login', '6000/min'), validate('json', uniauthExchangeBody), async (c) => {
    if (!uniauthEnabled(c.env)) throw new AppError('common.errNotFound');
    const body = c.req.valid('json');
    assertClientAllowed(c, body.client);
    const { session, user, created } = await uniauthCodeSignIn(
      c.env,
      {
        code: body.code,
        codeVerifier: body.code_verifier,
        redirectUri: body.redirect_uri,
        client: body.client,
        deviceLabel: body.device_label,
      },
      requestMeta(c),
    );
    return sessionResponse(c, session, user, created ? 201 : 200);
  })

  // AUTH_BACKEND=uniauth, the iOS / Android apps: sign in with a CycleUni passkey the system offers in the sign-in form. The
  // web signs in on CycleUni's own page instead, which offers them itself.
  .post('/passkey/options', ipRateLimit('login', '6000/min'), noBody(), async (c) => {
    if (!uniauthEnabled(c.env)) throw new AppError('common.errNotFound');
    return c.json(await passkeySignInOptions(c.env));
  })
  .post('/passkey', ipRateLimit('login', '6000/min'), validate('json', passkeySignInBody), async (c) => {
    if (!uniauthEnabled(c.env)) throw new AppError('common.errNotFound');
    const body = c.req.valid('json');
    const { session, user, created } = await passkeySignIn(
      c.env,
      { challengeId: body.challenge_id, response: body.response, client: body.client, deviceLabel: body.device_label },
      requestMeta(c),
    );
    return sessionResponse(c, session, user, created ? 201 : 200);
  })

  .post('/refresh', validate('json', refreshBody, { optional: true }), async (c) => {
    const bodyToken = c.req.valid('json').refresh_token;
    const cookies = cookieValues(c.req.header('Cookie'), COOKIE_REFRESH);
    if (bodyToken === undefined && cookies.length > 1) {
      // R-20: a second uc_rt can only have been planted (e.g. Domain= cookie from a sibling subdomain).
      clearWebSession(c);
      throw new AppError('auth.errDuplicateRefreshCookie');
    }
    const token = bodyToken ?? cookies[0];
    if (token === undefined || token === '') throw new AppError('auth.errSessionRevoked');
    await refreshThrottle(c, token);
    let session;
    try {
      session = await rotateRefresh(c.env, {
        token,
        channel: bodyToken !== undefined ? 'body' : 'cookie',
        originAllowed: originAllowed(c),
        meta: requestMeta(c),
      });
    } catch (e) {
      if (bodyToken === undefined && e instanceof AppError && e.status === 401) clearWebSession(c);
      throw e;
    }
    return sessionResponse(c, session, session.user);
  })

  .post(
    '/logout',
    requireAuth({ pendingTerms: true }),
    platformRateLimit('logout', '30/min'),
    validate('json', logoutBody, { optional: true }),
    async (c) => {
      const auth = getAuth(c);
      await revokeFamily(c.env, auth.family);
      const token = c.req.valid('json').refresh_token;
      if (token !== undefined) await revokeByRefreshToken(c.env, token, auth.userId);
      if (auth.via === 'cookie') clearWebSession(c);
      return c.body(null, 204);
    },
  )

  .post(
    '/logout-all',
    requireAuth({ pendingTerms: true }),
    requireRecentSignIn(),
    platformRateLimit('logout-all', '10/min'),
    noBody(),
    async (c) => {
      const auth = getAuth(c);
      await logoutAll(c.env, auth.userId, requestMeta(c));
      if (auth.via === 'cookie') clearWebSession(c);
      return c.body(null, 204);
    },
  )

  // Step-up: prove again who you are; answers a new session (auth_time = now) that replaces the one in use.
  .post('/reauth', requireAuth({ pendingTerms: true }), platformRateLimit('reauth', '10/min'), validate('json', reauthBody), async (c) => {
    const auth = getAuth(c);
    const { session, user } = await reauthenticate(
      c.env,
      { userId: auth.userId, familyId: auth.family },
      c.req.valid('json'),
      requestMeta(c),
    );
    return sessionResponse(c, session, user);
  });
