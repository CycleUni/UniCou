/**
 * Three-layer rate limiting (SDD §7 #11–13, carried over from UniBooks):
 *  1. apiThrottle        — Rate Limiting binding per user when the request carries a genuine access token
 *                          (UNICOU_API_USER_READ_LIMIT / UNICOU_API_USER_WRITE_LIMIT), else per IP
 *                          (UNICOU_API_READ_LIMIT / UNICOU_API_WRITE_LIMIT); `?v=` → UNICOU_CACHE_BYPASS_LIMIT.
 *  2. platformRateLimit / ipRateLimit — Rate Limiting binding per `scope:user|ip` / `scope:ip` (LIMIT_N_PER_MIN).
 *  3. rateLimit / outcomeLimit — RateLimiter DO fixed windows; outcomeLimit counts only failures.
 * Signed-out paths (sign-in, refresh, public join, calendar misses) are counted on bindings only, and anything that
 * still reaches a DO counter does so after a binding has capped the IP, and a signature check where there is one: each DO hit writes a row, and the free
 * plan's rows-written budget must not be what a flood of anonymous requests spends.
 * Keys use the user id when known, else CF-Connecting-IP (never X-Forwarded-For).
 * 429 body: { error: { code: 'common.errThrottled', wait } } + Retry-After (seconds).
 * Skipped under ENVIRONMENT=test unless RATE_LIMIT_IN_TEST=1.
 */
import type { Context, MiddlewareHandler } from 'hono';
import type { RateLimiter, WindowState } from '../durable-objects/RateLimiter';
import type { AppEnv, Env } from '../env';
import { AppError } from '../lib/errors';
import { JwtError, verifyJwtSignature } from '../lib/jwt';
import { POLICY, type WindowLimit } from '../lib/policy';
import { nowSeconds } from '../lib/time';
import { presentedAccessToken } from './auth';

const SAFE_METHODS = new Set(['GET', 'HEAD', 'OPTIONS']);
/** Rate Limiting bindings only support 10s/60s periods; ours are all 60s. */
const BINDING_PERIOD_SECONDS = 60;

export function throttled(waitSeconds: number): AppError {
  const wait = Math.max(1, Math.ceil(waitSeconds));
  return new AppError('common.errThrottled', { extra: { wait }, headers: { 'Retry-After': String(wait) } });
}

export function limitsDisabled(env: Env): boolean {
  return env.ENVIRONMENT === 'test' && env.RATE_LIMIT_IN_TEST !== '1';
}

export function clientIp(c: Context<AppEnv>): string {
  return c.req.header('CF-Connecting-IP') ?? 'unknown';
}

export function subjectKey(c: Context<AppEnv>): string {
  const uid = c.get('userId');
  return uid !== undefined ? `u:${uid}` : `ip:${clientIp(c)}`;
}

// ── layer 1 ────────────────────────────────────────────
/**
 * Who apiThrottle counts against, without touching D1 (it runs before authentication, SDD §5.3).
 *
 * A campus egresses through a handful of NAT IPs (Chihlee: ~4), so keying signed-in traffic by IP puts thousands of
 * students in one bucket at 08:10. Instead an access token whose HMAC checks out keys the request by its `sub`:
 *  - forging one needs SECRET_KEY, so a made-up or tampered token falls back to the IP bucket (no bypass);
 *  - expiry is ignored up to REFRESH_TTL: an expired token still proves who minted it, and at 08:10 most clients
 *    open with one (ACCESS_TTL is 15 min on the web, an hour in the App) — those 401s belong to the user, not to the shared IP;
 *  - bans, token_version and the rest are still enforced by authentication; this only picks a counter.
 * The verified id is NOT put on the context: authorization must only ever trust `authenticate`.
 */
export async function throttleSubject(c: Context<AppEnv>): Promise<{ kind: 'user' | 'ip'; key: string }> {
  const token = presentedAccessToken(c);
  if (token !== null) {
    try {
      const claims = await verifyJwtSignature(c.env.SECRET_KEY, 'access', token);
      if (claims.exp > nowSeconds() - POLICY.REFRESH_TTL / 1000) return { kind: 'user', key: `u:${claims.sub}` };
    } catch (e) {
      if (!(e instanceof JwtError)) throw e; // e.g. SECRET_KEY missing → 503, fail closed
    }
  }
  return { kind: 'ip', key: `ip:${clientIp(c)}` };
}

export const apiThrottle = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  if (limitsDisabled(c.env)) return next();
  const subject = await throttleSubject(c);
  const read = SAFE_METHODS.has(c.req.method);
  const binding =
    subject.kind === 'user'
      ? read
        ? c.env.UNICOU_API_USER_READ_LIMIT
        : c.env.UNICOU_API_USER_WRITE_LIMIT
      : read
        ? c.env.UNICOU_API_READ_LIMIT
        : c.env.UNICOU_API_WRITE_LIMIT;
  const { success } = await binding.limit({ key: subject.key });
  if (!success) throw throttled(BINDING_PERIOD_SECONDS);
  if (c.req.query('v') !== undefined) {
    const bypass = await c.env.UNICOU_CACHE_BYPASS_LIMIT.limit({ key: subject.key });
    if (!bypass.success) throw throttled(BINDING_PERIOD_SECONDS);
  }
  await next();
};

// ── layer 2 ────────────────────────────────────────────
export type PerMinute = '10/min' | '30/min' | '60/min' | '120/min' | '300/min' | '6000/min';

const PER_MINUTE_BINDING = {
  '10/min': 'UNICOU_LIMIT_10_PER_MIN',
  '30/min': 'UNICOU_LIMIT_30_PER_MIN',
  '60/min': 'UNICOU_LIMIT_60_PER_MIN',
  '120/min': 'UNICOU_LIMIT_120_PER_MIN',
  '300/min': 'UNICOU_LIMIT_300_PER_MIN',
  '6000/min': 'UNICOU_LIMIT_6000_PER_MIN',
} as const satisfies Record<PerMinute, keyof Env>;

/** One hit on a per-minute Rate Limiting binding under an explicit key (for keys known only inside a handler). */
export async function bindingLimit(env: Env, rate: PerMinute, key: string): Promise<void> {
  if (limitsDisabled(env)) return;
  const { success } = await env[PER_MINUTE_BINDING[rate]].limit({ key });
  if (!success) throw throttled(BINDING_PERIOD_SECONDS);
}

/** Route-level limit, keyed `scope:u:<id>` or `scope:ip:<ip>`. Mount after auth so user ids are known. */
export const platformRateLimit =
  (scope: string, rate: PerMinute): MiddlewareHandler<AppEnv> =>
  async (c, next) => {
    await bindingLimit(c.env, rate, `${scope}:${subjectKey(c)}`);
    await next();
  };

/** Route-level limit keyed by the client IP alone (`scope:ip:<ip>`), for signed-out routes that run before auth. */
export const ipRateLimit =
  (scope: string, rate: PerMinute): MiddlewareHandler<AppEnv> =>
  async (c, next) => {
    await bindingLimit(c.env, rate, `${scope}:ip:${clientIp(c)}`);
    await next();
  };

// ── layer 3 ────────────────────────────────────────────
export function limiterStub(env: Env, key: string): DurableObjectStub<RateLimiter> {
  return env.UNICOU_RATE_LIMITER.get(env.UNICOU_RATE_LIMITER.idFromName(key));
}

export function waitFor(state: WindowState, now: number): number {
  return (state.resetAt - now) / 1000;
}

type KeyFn = (c: Context<AppEnv>) => string | Promise<string>;

/** Count every request in a fixed window (hour/day-scale limits). */
export const rateLimit =
  (name: string, policy: WindowLimit, key: KeyFn = subjectKey): MiddlewareHandler<AppEnv> =>
  async (c, next) => {
    if (limitsDisabled(c.env)) return next();
    const now = Date.now();
    const state = await limiterStub(c.env, `${name}:${await key(c)}`).hit(policy.limit, policy.windowMs, now);
    if (!state.allowed) throw throttled(waitFor(state, now));
    await next();
  };

/**
 * Programmatic outcome limiter for services that know the key only after parsing (e.g. login per email).
 * `check()` throws 429 once the failure budget is spent; `fail()` records one failure.
 */
export function outcomeGuard(env: Env, name: string, policy: WindowLimit, key: string) {
  const stub = () => limiterStub(env, `${name}:${key}`);
  return {
    async check(): Promise<void> {
      if (limitsDisabled(env)) return;
      const now = Date.now();
      const state = await stub().peek(policy.limit, policy.windowMs, now);
      if (!state.allowed) throw throttled(waitFor(state, now));
    },
    /** Counts a failure; the window after it (null when limits are off). */
    async fail(): Promise<WindowState | null> {
      if (limitsDisabled(env)) return null;
      return stub().fail(policy.limit, policy.windowMs);
    },
  };
}

/** Default failure predicate: client errors other than 429 (we already refused) count as failures. */
const isFailure = (status: number): boolean => status >= 400 && status < 500 && status !== 429;

/** Only failed outcomes count (login, join code, attendance code). */
export const outcomeLimit =
  (name: string, policy: WindowLimit, opts: { key?: KeyFn; failed?: (status: number) => boolean } = {}): MiddlewareHandler<AppEnv> =>
  async (c, next) => {
    if (limitsDisabled(c.env)) return next();
    const guard = outcomeGuard(c.env, name, policy, await (opts.key ?? subjectKey)(c));
    await guard.check();
    await next();
    if ((opts.failed ?? isFailure)(c.res.status)) c.executionCtx.waitUntil(guard.fail());
  };

/** Count-every-event limiter for keys only known inside a handler (e.g. per e-mail). */
export async function hitLimit(env: Env, name: string, policy: WindowLimit, key: string): Promise<void> {
  if (limitsDisabled(env)) return;
  const now = Date.now();
  const state = await limiterStub(env, `${name}:${key}`).hit(policy.limit, policy.windowMs, now);
  if (!state.allowed) throw throttled(waitFor(state, now));
}
