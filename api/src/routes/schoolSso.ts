/**
 * /api/v1/auth/sso/* (SDD §22.20): sign in with the school's account.
 *   GET  /schools            schools whose sign-in is on (the sign-in page's buttons)
 *   GET  /{schoolId}/start   → 302 to the school's provider (a browser navigation, not an XHR)
 *   GET  /account/start      the apps: → 302 to CycleUni's sign-in page, every method (AUTH_BACKEND=uniauth)
 *   GET  /callback           ← the provider's redirect; web: session cookies + 302 into the App; native: 302 to the app
 *                            (its URI scheme, or on Windows the port of 127.0.0.1 it listens on)
 *   POST /exchange           native: one-time hand-off code + the app's PKCE verifier → tokens
 * The callback is a navigation, so failures are redirects too: /login?sso_error=<code> (web) or the app's URI with
 * `sso_error=<code>` (native, when the flow is known to be native).
 */
import { Hono, type Context } from 'hono';
import { deleteCookie, getCookie, setCookie } from 'hono/cookie';
import type { AppEnv, Env } from '../env';
import { cached } from '../lib/cache';
import { AppError } from '../lib/errors';
import { getOriginConfig, selfOrigin } from '../lib/origins';
import { setWebSession } from '../lib/session';
import { signedOutAt } from '../lib/signedOut';
import { now } from '../lib/time';
import { ipRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { ssoAccountStartQuery, ssoCallbackQuery, ssoExchangeBody, ssoStartQuery } from '../schemas/schools';
import { exchangeSchoolHandoff, finishSchoolSignIn, SchoolSignInError, startSchoolSignIn } from '../services/accounts/schoolSso';
import { uniauthEnabled } from '../services/accounts/uniauth';
import { uniauthSsoSchools } from '../services/schools/registry';
import { listSsoSchools } from '../services/schools/sso';
import { requestMeta, sessionResponse } from './helpers';

/** Binds a web sign-in to the browser that started it (host-only, sent back on the provider's top-level redirect). */
const COOKIE_BINDING = '__Host-uc_sso';
const BINDING_MAX_AGE = 600;

function origin(c: Context<AppEnv>): string {
  const cfg = getOriginConfig(c.env);
  const o = cfg instanceof Error ? null : selfOrigin(c.req.raw, cfg);
  if (o === null) throw new AppError('common.errForbiddenOrigin');
  return o;
}

const signedOutHere = (c: Context<AppEnv>): number | undefined => signedOutAt(c.req.header('Cookie'), now());

function noStore(c: Context<AppEnv>): void {
  c.header('Cache-Control', 'no-store');
}

export const SSO_SCHOOLS_NS = 'sso-schools';

/**
 * Schools whose own sign-in is on: the buttons of the sign-in page. Also carried by `GET /status`, so the sign-in page
 * asks once. A failure to ask UniAuth just means no school buttons: the other ways to sign in still work.
 */
export async function publicSsoSchools(env: Env): Promise<{ id: string; name: string; button_label: string | null }[]> {
  // Wrapped: cached() never stores an empty answer as null, but a list is always stored; 30 s is as fresh as the notice.
  return cached(env, SSO_SCHOOLS_NS, 'list', 30, async () =>
    uniauthEnabled(env)
      ? await uniauthSsoSchools(env).catch((e: unknown) => {
          console.warn(JSON.stringify({ level: 'warn', msg: 'uniauth.sso_schools_failed', err: String(e) }));
          return [];
        })
      : await listSsoSchools(env),
  );
}

export const schoolSsoRoutes = new Hono<AppEnv>()
  .get('/callback', ipRateLimit('login', '6000/min'), validate('query', ssoCallbackQuery), async (c) => {
    noStore(c);
    const q = c.req.valid('query');
    const binding = getCookie(c, COOKIE_BINDING);
    deleteCookie(c, COOKIE_BINDING, { secure: true, path: '/' });
    try {
      const res = await finishSchoolSignIn(c.env, origin(c), { ...q, binding, signedOutAt: signedOutHere(c) }, requestMeta(c));
      if (res.client === 'native') return c.redirect(`${res.redirect}?code=${encodeURIComponent(res.code)}`, 302);
      const s = res.signIn.session;
      setWebSession(c, {
        access: s.accessToken,
        refresh: s.refreshToken,
        accessExp: s.accessExp,
        refreshExp: s.refreshExp,
        now: s.issuedAt,
      });
      return c.redirect(res.returnTo, 302);
    } catch (e) {
      if (!(e instanceof SchoolSignInError)) throw e;
      const { error } = e;
      if (error.status >= 500)
        console.error(JSON.stringify({ level: 'error', msg: 'school sign-in failed', code: error.code, cause: String(error.cause) }));
      const target = e.client === 'native' ? e.redirect : '/login';
      return c.redirect(`${target}?sso_error=${encodeURIComponent(error.code)}`, 302);
    }
  })

  .post('/exchange', ipRateLimit('login', '6000/min'), validate('json', ssoExchangeBody), async (c) => {
    const body = c.req.valid('json');
    const { session, user, me, created } = await exchangeSchoolHandoff(
      c.env,
      { code: body.code, verifier: body.code_verifier, deviceLabel: body.device_label },
      requestMeta(c),
    );
    return sessionResponse(c, session, me ?? user, created ? 201 : 200);
  })

  .get('/account/start', ipRateLimit('login', '6000/min'), validate('query', ssoAccountStartQuery), async (c) => {
    noStore(c);
    const q = c.req.valid('query');
    const { location } = await startSchoolSignIn(c.env, origin(c), {
      schoolId: null,
      client: 'native',
      codeChallenge: q.code_challenge,
      port: q.port,
      method: q.method,
      reauth: q.reauth !== undefined,
    });
    return c.redirect(location, 302);
  })

  .get(
    '/:schoolId/start',
    ipRateLimit('login', '6000/min'),
    validate('param', params.schoolId),
    validate('query', ssoStartQuery),
    async (c) => {
      noStore(c);
      const q = c.req.valid('query');
      const { location, binding } = await startSchoolSignIn(c.env, origin(c), {
        schoolId: c.req.valid('param').schoolId,
        client: q.client,
        returnTo: q.return_to,
        codeChallenge: q.code_challenge,
        port: q.port,
        fresh: signedOutHere(c) !== undefined,
      });
      if (binding !== null) {
        setCookie(c, COOKIE_BINDING, binding, { httpOnly: true, secure: true, sameSite: 'Lax', path: '/', maxAge: BINDING_MAX_AGE });
      }
      return c.redirect(location, 302);
    },
  );
