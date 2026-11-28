/**
 * Three-layer rate limiting (SDD §7 #11–13, 承襲 UniBooks):
 *  1. apiThrottle        — Rate Limiting binding per IP (UNICOU_API_READ_LIMIT / UNICOU_API_WRITE_LIMIT; `?v=` → UNICOU_CACHE_BYPASS_LIMIT).
 *  2. platformRateLimit  — Rate Limiting binding per `scope:user|ip` (LIMIT_N_PER_MIN).
 *  3. rateLimit / outcomeLimit — RateLimiter DO fixed windows; outcomeLimit counts only failures.
 * Keys use the user id when known, else CF-Connecting-IP (never X-Forwarded-For).
 * 429 body: { error: { code: 'common.errThrottled', wait } } + Retry-After (seconds).
 * Skipped under ENVIRONMENT=test unless RATE_LIMIT_IN_TEST=1.
 */
import type { Context, MiddlewareHandler } from 'hono';
import type { RateLimiter, WindowState } from '../durable-objects/RateLimiter';
import type { AppEnv, Env } from '../env';
import { AppError } from '../lib/errors';
import type { WindowLimit } from '../lib/policy';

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

// ── 第 1 層 ────────────────────────────────────────────
export const apiThrottle = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  if (limitsDisabled(c.env)) return next();
  const ip = clientIp(c);
  const binding = SAFE_METHODS.has(c.req.method) ? c.env.UNICOU_API_READ_LIMIT : c.env.UNICOU_API_WRITE_LIMIT;
  const { success } = await binding.limit({ key: ip });
  if (!success) throw throttled(BINDING_PERIOD_SECONDS);
  if (c.req.query('v') !== undefined) {
    const bypass = await c.env.UNICOU_CACHE_BYPASS_LIMIT.limit({ key: ip });
    if (!bypass.success) throw throttled(BINDING_PERIOD_SECONDS);
  }
  await next();
};

// ── 第 2 層 ────────────────────────────────────────────
export type PerMinute = '10/min' | '30/min' | '60/min' | '120/min';

const PER_MINUTE_BINDING = {
  '10/min': 'UNICOU_LIMIT_10_PER_MIN',
  '30/min': 'UNICOU_LIMIT_30_PER_MIN',
  '60/min': 'UNICOU_LIMIT_60_PER_MIN',
  '120/min': 'UNICOU_LIMIT_120_PER_MIN',
} as const satisfies Record<PerMinute, keyof Env>;

/** Route-level limit, keyed `scope:u:<id>` or `scope:ip:<ip>`. Mount after auth so user ids are known. */
export const platformRateLimit =
  (scope: string, rate: PerMinute): MiddlewareHandler<AppEnv> =>
  async (c, next) => {
    if (limitsDisabled(c.env)) return next();
    const { success } = await c.env[PER_MINUTE_BINDING[rate]].limit({ key: `${scope}:${subjectKey(c)}` });
    if (!success) throw throttled(BINDING_PERIOD_SECONDS);
    await next();
  };

// ── 第 3 層 ────────────────────────────────────────────
export function limiterStub(env: Env, key: string): DurableObjectStub<RateLimiter> {
  return env.UNICOU_RATE_LIMITER.get(env.UNICOU_RATE_LIMITER.idFromName(key));
}

function waitFor(state: WindowState, now: number): number {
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
    async fail(): Promise<void> {
      if (limitsDisabled(env)) return;
      await stub().fail(policy.limit, policy.windowMs);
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
