/**
 * Sign-in through UniAuth's hosted page (UniAuth docs/08 §D.1, docs/02 §4.1): authorization code + PKCE. In production UniAuth
 * makes every staff account `passkey_required`, so an admin cannot sign in with UniCou's password / Google / Apple (UniAuth answers
 * `auth.errSecondFactorRequired`); the passkey step runs on cycleuni.com's own origin, which needs no Related Origin Requests.
 * Same design as UniBooks' uniauthHosted.ts.
 *
 *   start    → `state`, a PKCE verifier and a `nonce` in ONE signed short-lived cookie (no D1, no KV), then a redirect to
 *              {UNIAUTH_AUTHORIZE_URL}?client_id=unicou&redirect_uri=…&state=…&code_challenge=…&nonce=…[&require=passkey]
 *   callback → cookie checked (signature, age, state) and cleared in the same response; the code is redeemed with ONE
 *              `exchangeCode`; the nonce must come back; the person is mirrored (standing write-through) and signed in like
 *              any UniAuth sign-in (ban / restriction checks, session family, audit); web session cookies; 302 to `next`.
 *
 * Replay: the cookie is stateless, so a replay is stopped by UniAuth's single-use code (and the nonce), not by this cookie.
 * `next` is only ever a path on this site (see safeNext) and is read back from the sealed cookie, never from the callback URL.
 * Failures are redirects to `<login>?sso_error=<code>` (the convention of the school sign-in): one of a fixed set of codes, never
 * UniAuth's own text and never the restriction details (the person sees those after signing in elsewhere, or at the appeal link).
 * The cookie is `__Host-` (Secure, Path=/, no Domain), HttpOnly, SameSite=Lax: it must come back on the top-level redirect from
 * cycleuni.com, which Strict would not allow. Its MAC key is HKDF(SECRET_KEY, "unicou/uniauth-hosted").
 */
import type { Env } from '../../env';
import {
  derivedHmacKey,
  fromBase64Url,
  hmacSign,
  randomToken,
  requireSecret,
  sha256B64Url,
  timingSafeEqual,
  toBase64Url,
} from '../../lib/crypto';
import { AppError, type ErrorCode } from '../../lib/errors';
import { UNIAUTH_AUTHORIZE_URL } from '../../lib/uniauth';
import { now } from '../../lib/time';
import type { RequestMeta } from '../admin/audit';
import { startUniauthSession, type SessionResult } from './auth';
import { mirrorUser, syncConsent, unwrapAuth } from './uniauth';

export const HOSTED_COOKIE = '__Host-uc_ua';
export const HOSTED_COOKIE_SECONDS = 10 * 60;
export const CALLBACK_PATH = '/api/v1/auth/uniauth/callback';
/** The client id UniAuth knows UniCou by (its `clients` row; the callback URL is registered on it). */
export const CLIENT_ID = 'unicou';
/** Where the admin console lives (admin/astro.config.mjs `base`): a sign-in that started there fails back to its login page. */
const ADMIN_BASE = '/admin';
const enc = new TextEncoder();
const dec = new TextDecoder();
const KEY_INFO = 'unicou/uniauth-hosted';

interface Pending {
  /** state */
  s: string;
  /** PKCE verifier */
  v: string;
  /** nonce */
  n: string;
  /** next (a site path) */
  x: string;
  /** the passkey was required (`require=passkey`): the answer must say the person used one */
  p: boolean;
  /** expires (epoch seconds) */
  e: number;
}

async function seal(env: Env, p: Pending): Promise<string> {
  const body = toBase64Url(enc.encode(JSON.stringify(p)));
  const mac = await hmacSign(await derivedHmacKey(requireSecret(env.SECRET_KEY), KEY_INFO), body);
  return `${body}.${toBase64Url(mac)}`;
}

/** The cookie's content, or null: absent, malformed, a bad MAC, or older than its expiry. */
async function open(env: Env, value: string | undefined): Promise<Pending | null> {
  if (value === undefined || value === '') return null;
  const [body, mac, extra] = value.split('.');
  if (body === undefined || mac === undefined || body === '' || mac === '' || extra !== undefined) return null;
  try {
    const expected = await hmacSign(await derivedHmacKey(requireSecret(env.SECRET_KEY), KEY_INFO), body);
    if (!timingSafeEqual(expected, fromBase64Url(mac))) return null;
    const p = JSON.parse(dec.decode(fromBase64Url(body))) as Partial<Pending>;
    if (
      typeof p.s !== 'string' ||
      typeof p.v !== 'string' ||
      typeof p.n !== 'string' ||
      typeof p.x !== 'string' ||
      typeof p.p !== 'boolean' ||
      typeof p.e !== 'number'
    )
      return null;
    return p.e * 1000 > now() ? (p as Pending) : null;
  } catch (e) {
    // requireSecret's AppError (SECRET_KEY unusable) is a server fault, not a bad cookie.
    if (e instanceof AppError) throw e;
    return null;
  }
}

/**
 * A path on this site, or '/'. One leading slash; not `//host` or `/\host` (a browser reads both as another site); no backslash or
 * control character anywhere; not longer than 512.
 */
export function safeNext(raw: unknown): string {
  if (typeof raw !== 'string' || raw.length === 0 || raw.length > 512) return '/';
  if (!raw.startsWith('/') || raw.startsWith('//') || raw.startsWith('/\\')) return '/';
  // eslint-disable-next-line no-control-regex
  if (/[\\\u0000-\u001f\u007f]/.test(raw)) return '/';
  try {
    if (new URL(raw, 'http://site.invalid').origin !== 'http://site.invalid') return '/';
  } catch {
    return '/';
  }
  return raw;
}

/** The sign-in page a failure goes back to: the admin console's when `next` is inside it, else the App's. */
export function loginFor(next: string | null): string {
  return next !== null && (next === ADMIN_BASE || next.startsWith(`${ADMIN_BASE}/`) || next.startsWith(`${ADMIN_BASE}?`))
    ? `${ADMIN_BASE}/login/`
    : '/login';
}

/** UNIAUTH_AUTHORIZE_URL, or UniAuth's. https only (http on localhost in development / test); anything else is a configuration error. */
function authorizeUrl(env: Env): URL {
  const raw = env.UNIAUTH_AUTHORIZE_URL?.trim() || UNIAUTH_AUTHORIZE_URL;
  let u: URL;
  try {
    u = new URL(raw);
  } catch {
    throw new AppError('common.errUnavailable');
  }
  const local =
    (env.ENVIRONMENT === 'development' || env.ENVIRONMENT === 'test') &&
    u.protocol === 'http:' &&
    ['localhost', '127.0.0.1'].includes(u.hostname);
  if (u.protocol !== 'https:' && !local) throw new AppError('common.errUnavailable');
  return u;
}

export interface HostedStart {
  location: string;
  cookie: string;
}

export async function startHosted(env: Env, origin: string, input: { next?: unknown; requirePasskey: boolean }): Promise<HostedStart> {
  const state = randomToken(16);
  const verifier = randomToken(32);
  const nonce = randomToken(16);
  const cookie = await seal(env, {
    s: state,
    v: verifier,
    n: nonce,
    x: safeNext(input.next),
    p: input.requirePasskey,
    e: Math.floor(now() / 1000) + HOSTED_COOKIE_SECONDS,
  });
  const url = authorizeUrl(env);
  url.searchParams.set('client_id', CLIENT_ID);
  url.searchParams.set('redirect_uri', origin + CALLBACK_PATH);
  url.searchParams.set('state', state);
  url.searchParams.set('code_challenge', await sha256B64Url(verifier));
  url.searchParams.set('code_challenge_method', 'S256');
  url.searchParams.set('nonce', nonce);
  if (input.requirePasskey) url.searchParams.set('require', 'passkey');
  return { location: url.toString(), cookie };
}

/** A callback that did not sign anyone in: where to send the browser and the `sso_error` code to show there. */
export class HostedSignInError extends Error {
  constructor(
    readonly code: ErrorCode,
    readonly login: string,
  ) {
    super(code);
    this.name = 'HostedSignInError';
  }
}

/** The refusals the person can act on; everything else (UniAuth's text, mirror conflicts) is one generic code. */
const PASS_THROUGH = new Set<string>([
  'auth.errAccountRestricted',
  'auth.errAccountDisabled',
  'auth.errSecondFactorRequired',
  'auth.errStaffPasskeyRequired',
]);

export interface HostedCallback {
  code?: string | undefined;
  state?: string | undefined;
  error?: string | undefined;
  /** The cookie's value. */
  cookie?: string | undefined;
}

/**
 * Redeem the code and sign in. Returns the web session and where to go; throws HostedSignInError for every refusal.
 * Exactly one UniAuth call (`exchangeCode`), and none when the cookie or the state is wrong.
 */
export async function finishHosted(
  env: Env,
  origin: string,
  input: HostedCallback,
  meta: RequestMeta,
): Promise<SessionResult & { next: string }> {
  const pending = await open(env, input.cookie);
  const login = loginFor(pending?.x ?? null);
  const fail = (code: ErrorCode = 'auth.errUniauthSignInFailed') => new HostedSignInError(code, login);
  if (pending === null) throw fail();
  const state = enc.encode(input.state ?? '');
  if (!timingSafeEqual(state, enc.encode(pending.s))) throw fail();
  if (input.error !== undefined) throw fail();
  const code = input.code ?? '';
  if (code === '' || code.length > 256) throw fail();

  try {
    const r = unwrapAuth(await env.UNICOU_AUTH.exchangeCode({ code, codeVerifier: pending.v, redirectUri: origin + CALLBACK_PATH }));
    // The nonce binds the code to the request this browser started.
    if (typeof r.ctx?.nonce !== 'string' || !timingSafeEqual(enc.encode(r.ctx.nonce), enc.encode(pending.n))) throw fail();
    // `require=passkey` is enforced by UniAuth's authorize; the answer is checked too, so a code obtained without it is no entry.
    if (pending.p && !(Array.isArray(r.ctx.amr) && r.ctx.amr.includes('passkey'))) throw fail('auth.errSecondFactorRequired');
    const user = await mirrorUser(env, r.user, r.standing);
    await syncConsent(env, user.id, r.consentsRequired);
    const res = await startUniauthSession(env, user, 'uniauth_hosted', { client: 'web', deviceLabel: 'hosted-login' }, meta);
    return { ...res, next: pending.x };
  } catch (e) {
    if (e instanceof HostedSignInError) throw e;
    if (e instanceof AppError && PASS_THROUGH.has(e.code)) throw fail(e.code);
    if (!(e instanceof AppError) || e.status >= 500) {
      console.error(
        JSON.stringify({ level: 'error', msg: 'uniauth hosted sign-in failed', cause: String(e instanceof AppError ? e.code : e) }),
      );
    }
    throw fail();
  }
}
