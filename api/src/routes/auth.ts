/** /api/v1/auth/* (SDD §9.2 帳號). */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { POLICY } from '../lib/policy';
import { clearWebSession, COOKIE_REFRESH, cookieValues } from '../lib/session';
import { verifyTurnstile } from '../lib/turnstile';
import { getAuth, requireAuth, requireRecentSignIn } from '../middleware/auth';
import { clientIp, hitLimit, platformRateLimit, rateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { appleSignInBody, googleSignInBody, loginBody, logoutBody, reauthBody, refreshBody } from '../schemas/auth';
import { appleSignIn, googleSignIn, login, logoutAll, reauthenticate } from '../services/accounts/auth';
import { revokeByRefreshToken, revokeFamily, rotateRefresh } from '../services/accounts/sessions';
import { findUserById, normaliseEmail } from '../services/accounts/users';
import { assertClientAllowed, originAllowed, requestMeta, sessionResponse } from './helpers';

const byIp = (c: Parameters<typeof clientIp>[0]) => `ip:${clientIp(c)}`;
/** Per-IP ceiling for the public token endpoint (see POLICY.AUTH_IP_LIMIT). */
const authIp = (name: string) => rateLimit(name, POLICY.AUTH_IP_LIMIT, byIp);

/**
 * E-mail is not sent (for now): no self-registration, e-mail verification, activation link or password reset. Accounts
 * come from Google / Apple sign-in (which also claims a pending roster / TA invitation, see providerSignIn).
 */
export const authRoutes = new Hono<AppEnv>()
  .post('/login', rateLimit('login-ip', POLICY.LOGIN_IP_LIMIT, byIp), validate('json', loginBody), async (c) => {
    const body = c.req.valid('json');
    // Per (e-mail, IP): per e-mail alone, anyone could keep a known address from signing in.
    await hitLimit(c.env, 'login-account', POLICY.LOGIN_ACCOUNT_LIMIT, `${normaliseEmail(body.email)}|${clientIp(c)}`);
    assertClientAllowed(c, body.client);
    await verifyTurnstile(c.env, body.turnstile_token, c.req.header('CF-Connecting-IP'));
    const { session, user } = await login(
      c.env,
      { email: body.email, password: body.password, client: body.client, deviceLabel: body.device_label, ip: clientIp(c) },
      requestMeta(c),
    );
    return sessionResponse(c, session, user);
  })

  // Google sign-in (UniBooks' design): verified Google ID token → session; creates or links the account.
  .post('/google', rateLimit('login-ip', POLICY.LOGIN_IP_LIMIT, byIp), validate('json', googleSignInBody), async (c) => {
    const body = c.req.valid('json');
    assertClientAllowed(c, body.client);
    const { session, user, created } = await googleSignIn(
      c.env,
      { credential: body.credential, client: body.client, deviceLabel: body.device_label, createAccount: body.create_account },
      requestMeta(c),
    );
    return sessionResponse(c, session, user, created ? 201 : 200);
  })

  // Sign in with Apple (SDD §22.15), like Google: verified identity token → session; creates or links the account.
  .post('/apple', rateLimit('login-ip', POLICY.LOGIN_IP_LIMIT, byIp), validate('json', appleSignInBody), async (c) => {
    const body = c.req.valid('json');
    assertClientAllowed(c, body.client);
    const { session, user, created } = await appleSignIn(
      c.env,
      {
        credential: body.credential,
        name: body.name,
        client: body.client,
        deviceLabel: body.device_label,
        createAccount: body.create_account,
      },
      requestMeta(c),
    );
    return sessionResponse(c, session, user, created ? 201 : 200);
  })

  .post('/refresh', authIp('refresh'), validate('json', refreshBody, { optional: true }), async (c) => {
    const bodyToken = c.req.valid('json').refresh_token;
    const cookies = cookieValues(c.req.header('Cookie'), COOKIE_REFRESH);
    if (bodyToken === undefined && cookies.length > 1) {
      // R-20: a second uc_rt can only have been planted (e.g. Domain= cookie from a sibling subdomain).
      clearWebSession(c);
      throw new AppError('auth.errDuplicateRefreshCookie');
    }
    const token = bodyToken ?? cookies[0];
    if (token === undefined || token === '') throw new AppError('auth.errSessionRevoked');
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
    const user = await findUserById(c.env, session.userId);
    if (user === null) throw new AppError('auth.errSessionRevoked');
    return sessionResponse(c, session, user);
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
  .post(
    '/reauth',
    requireAuth({ pendingTerms: true }),
    rateLimit('login-ip', POLICY.LOGIN_IP_LIMIT, byIp),
    validate('json', reauthBody),
    async (c) => {
      const auth = getAuth(c);
      const { session, user } = await reauthenticate(
        c.env,
        { userId: auth.userId, familyId: auth.family },
        c.req.valid('json'),
        requestMeta(c),
      );
      return sessionResponse(c, session, user);
    },
  );
