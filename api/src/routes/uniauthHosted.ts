/**
 * /api/v1/auth/uniauth/* (docs/06-standing-mirror.md §13): sign in on UniAuth's hosted page, for the people UniCou's own
 * password / Google / Apple cannot serve: staff, whom UniAuth requires to use a passkey (`require=passkey`).
 *   GET /start?next=/path[&require=passkey]   → 302 to UniAuth's authorize page (a browser navigation, not an XHR)
 *   GET /callback?code&state                  ← UniAuth's redirect; web session cookies + 302 to `next`, or
 *                                               302 to `<login>?sso_error=<code>`
 * Only with AUTH_BACKEND=uniauth (404 otherwise). The callback URL must be registered as a redirect_uri of the `unicou` client.
 */
import { Hono, type Context } from 'hono';
import { deleteCookie, getCookie, setCookie } from 'hono/cookie';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { getOriginConfig, selfOrigin } from '../lib/origins';
import { POLICY } from '../lib/policy';
import { setWebSession } from '../lib/session';
import { clientIp, rateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { uniauthCallbackQuery, uniauthStartQuery } from '../schemas/auth';
import { uniauthEnabled } from '../services/accounts/uniauth';
import { finishHosted, HOSTED_COOKIE, HOSTED_COOKIE_SECONDS, HostedSignInError, startHosted } from '../services/accounts/uniauthHosted';
import { requestMeta } from './helpers';

function origin(c: Context<AppEnv>): string {
  const cfg = getOriginConfig(c.env);
  const o = cfg instanceof Error ? null : selfOrigin(c.req.raw, cfg);
  if (o === null) throw new AppError('common.errForbiddenOrigin');
  return o;
}

const byIp = (c: Context<AppEnv>) => `ip:${clientIp(c)}`;

export const uniauthHostedRoutes = new Hono<AppEnv>()
  .get('/start', rateLimit('login-ip', POLICY.LOGIN_IP_LIMIT, byIp), validate('query', uniauthStartQuery), async (c) => {
    if (!uniauthEnabled(c.env)) throw new AppError('common.errNotFound');
    c.header('Cache-Control', 'no-store');
    const q = c.req.valid('query');
    const { location, cookie } = await startHosted(c.env, origin(c), { next: q.next, requirePasskey: q.require === 'passkey' });
    setCookie(c, HOSTED_COOKIE, cookie, { httpOnly: true, secure: true, sameSite: 'Lax', path: '/', maxAge: HOSTED_COOKIE_SECONDS });
    return c.redirect(location, 302);
  })

  .get('/callback', rateLimit('login-ip', POLICY.LOGIN_IP_LIMIT, byIp), validate('query', uniauthCallbackQuery), async (c) => {
    if (!uniauthEnabled(c.env)) throw new AppError('common.errNotFound');
    c.header('Cache-Control', 'no-store');
    const q = c.req.valid('query');
    const cookie = getCookie(c, HOSTED_COOKIE);
    // Used or not, the response clears the cookie.
    deleteCookie(c, HOSTED_COOKIE, { secure: true, path: '/' });
    try {
      const res = await finishHosted(c.env, origin(c), { ...q, cookie }, requestMeta(c));
      const s = res.session;
      setWebSession(c, {
        access: s.accessToken,
        refresh: s.refreshToken,
        accessExp: s.accessExp,
        refreshExp: s.refreshExp,
        now: s.issuedAt,
      });
      return c.redirect(res.next, 302);
    } catch (e) {
      if (!(e instanceof HostedSignInError)) throw e;
      return c.redirect(`${e.login}?sso_error=${encodeURIComponent(e.code)}`, 302);
    }
  });
