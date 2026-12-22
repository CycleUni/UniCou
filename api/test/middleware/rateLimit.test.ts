import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { Hono } from 'hono';
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import type { AppEnv, Env } from '../../src/env';
import { errorHandler } from '../../src/middleware/error';
import { signJwt } from '../../src/lib/jwt';
import { POLICY } from '../../src/lib/policy';
import { nowSeconds } from '../../src/lib/time';
import { outcomeLimit, platformRateLimit, rateLimit } from '../../src/middleware/rateLimit';
import { testEnv } from '../helpers/app';

type Call = { binding: string; key: string };

/** Fake Rate Limiting bindings that record calls and refuse once `budget` is spent per binding. */
function fakeLimits(budget: Partial<Record<string, number>> = {}) {
  const calls: Call[] = [];
  const used: Record<string, number> = {};
  const make = (binding: string): RateLimit => ({
    limit: ({ key }) => {
      calls.push({ binding, key });
      used[binding] = (used[binding] ?? 0) + 1;
      return Promise.resolve({ success: used[binding] <= (budget[binding] ?? Infinity) });
    },
  });
  const names = [
    'UNICOU_API_READ_LIMIT',
    'UNICOU_API_WRITE_LIMIT',
    'UNICOU_API_USER_READ_LIMIT',
    'UNICOU_API_USER_WRITE_LIMIT',
    'UNICOU_CACHE_BYPASS_LIMIT',
    'UNICOU_LIMIT_10_PER_MIN',
    'UNICOU_LIMIT_30_PER_MIN',
    'UNICOU_LIMIT_60_PER_MIN',
    'UNICOU_LIMIT_120_PER_MIN',
  ] as const;
  const bindings = Object.fromEntries(names.map((n) => [n, make(n)])) as Pick<Env, (typeof names)[number]>;
  return { calls, bindings };
}

const API = 'http://localhost:8787';
type ErrBody = { error: { code: string; wait: number } };

describe('apiThrottle (layer 1)', () => {
  it('is skipped under ENVIRONMENT=test by default', async () => {
    const { calls, bindings } = fakeLimits({ UNICOU_API_READ_LIMIT: 0 });
    const res = await app.request(`${API}/api/v1/health`, {}, testEnv(bindings));
    expect(res.status).toBe(200);
    expect(calls).toEqual([]);
  });

  it('anonymous: uses the per-IP read binding for GET and write binding for POST, keyed by CF-Connecting-IP', async () => {
    const { calls, bindings } = fakeLimits();
    const env = testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' });
    const headers = { 'CF-Connecting-IP': '203.0.113.7', 'X-Forwarded-For': '198.51.100.1' };
    await app.request(`${API}/api/v1/health`, { headers }, env);
    await app.request(`${API}/api/v1/health`, { method: 'POST', headers }, env);
    expect(calls).toEqual([
      { binding: 'UNICOU_API_READ_LIMIT', key: 'ip:203.0.113.7' },
      { binding: 'UNICOU_API_WRITE_LIMIT', key: 'ip:203.0.113.7' },
    ]);
  });

  it('returns 429 common.errThrottled with wait and Retry-After, before the origin guard', async () => {
    const { bindings } = fakeLimits({ UNICOU_API_WRITE_LIMIT: 0 });
    const env = testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' });
    const res = await app.request(`${API}/api/v1/health`, { method: 'POST', headers: { Origin: 'https://evil.example' } }, env);
    expect(res.status).toBe(429);
    expect(res.headers.get('Retry-After')).toBe('60');
    expect(await res.json<ErrBody>()).toMatchObject({ error: { code: 'common.errThrottled', wait: 60 } });
  });

  it('applies UNICOU_CACHE_BYPASS_LIMIT to ?v= requests', async () => {
    const { calls, bindings } = fakeLimits({ UNICOU_CACHE_BYPASS_LIMIT: 0 });
    const env = testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' });
    expect((await app.request(`${API}/api/v1/health`, {}, env)).status).toBe(200);
    expect((await app.request(`${API}/api/v1/health?v=2`, {}, env)).status).toBe(429);
    expect(calls.filter((c) => c.binding === 'UNICOU_CACHE_BYPASS_LIMIT')).toHaveLength(1);
  });

  it('carries CORS headers on 429 so the App can read the wait time', async () => {
    const { bindings } = fakeLimits({ UNICOU_API_READ_LIMIT: 0 });
    const appOrigin = 'http://localhost:8080';
    const res = await app.request(
      `${API}/api/v1/health`,
      { headers: { Origin: appOrigin } },
      testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' }),
    );
    expect(res.status).toBe(429);
    expect(res.headers.get('Access-Control-Allow-Origin')).toBe(appOrigin);
  });
});

/** An access token for `sub` signed with `secret` (default: the test SECRET_KEY); no D1 row behind it. */
function accessToken(sub: string, opts: { secret?: string; exp?: number; type?: 'access' | 'refresh' } = {}) {
  const exp = opts.exp ?? nowSeconds() + 900;
  return signJwt(
    opts.secret ?? testEnv().SECRET_KEY,
    opts.type ?? 'access',
    sub,
    { auth_time: 0, fam: 'f', tv: 0 },
    { iat: exp - 900, exp },
  );
}

describe('apiThrottle subject (layer 1, per user)', () => {
  const IP = '203.0.113.50';
  const send = async (env: Env, init: { method?: string; token?: string; cookie?: string; path?: string } = {}) => {
    const headers: Record<string, string> = { 'CF-Connecting-IP': IP };
    if (init.token !== undefined) headers.Authorization = `Bearer ${init.token}`;
    if (init.cookie !== undefined) headers.Cookie = `__Host-uc_at=${init.cookie}`;
    return app.request(`${API}/api/v1${init.path ?? '/health'}`, { method: init.method ?? 'GET', headers }, env);
  };

  it('a genuine Bearer access token is counted per user on the user bindings, without any D1 lookup', async () => {
    const { calls, bindings } = fakeLimits();
    const env = testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' });
    const sub = `ghost-${crypto.randomUUID()}`; // no such user: only the signature was checked
    const token = await accessToken(sub);
    await send(env, { token });
    await send(env, { token, method: 'POST' });
    expect(calls).toEqual([
      { binding: 'UNICOU_API_USER_READ_LIMIT', key: `u:${sub}` },
      { binding: 'UNICOU_API_USER_WRITE_LIMIT', key: `u:${sub}` },
    ]);
  });

  it('reads the access cookie when there is no Authorization header', async () => {
    const { calls, bindings } = fakeLimits();
    const env = testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' });
    await send(env, { cookie: await accessToken('cookie-user') });
    expect(calls).toEqual([{ binding: 'UNICOU_API_USER_READ_LIMIT', key: 'u:cookie-user' }]);
  });

  it('an expired but genuine token still counts per user (08:10: most clients open with one)', async () => {
    const { calls, bindings } = fakeLimits();
    const env = testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' });
    const res = await send(env, { token: await accessToken('late-user', { exp: nowSeconds() - 3600 }), path: '/me' });
    expect(res.status).toBe(401); // authentication still refuses it
    expect(calls).toEqual([{ binding: 'UNICOU_API_USER_READ_LIMIT', key: 'u:late-user' }]);
  });

  it('a token expired for longer than REFRESH_TTL falls back to the IP', async () => {
    const { calls, bindings } = fakeLimits();
    const env = testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' });
    await send(env, { token: await accessToken('stale', { exp: nowSeconds() - POLICY.REFRESH_TTL / 1000 - 60 }) });
    expect(calls).toEqual([{ binding: 'UNICOU_API_READ_LIMIT', key: `ip:${IP}` }]);
  });

  it('forged, tampered, wrong-type or malformed tokens cannot pick a user bucket: they fall back to the IP', async () => {
    const { calls, bindings } = fakeLimits();
    const env = testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' });
    const genuine = await accessToken('victim');
    const [h, , sig] = genuine.split('.') as [string, string, string];
    const otherPayload = btoa(JSON.stringify({ sub: 'attacker', token_type: 'access', jti: 'x', iat: 0, exp: 9e9 }))
      .replace(/\+/g, '-')
      .replace(/\//g, '_')
      .replace(/=+$/, '');
    const tokens = [
      await accessToken('victim', { secret: 'x'.repeat(40) }), // signed with another key
      `${h}.${otherPayload}.${sig}`, // payload swapped under a genuine signature
      await accessToken('victim', { type: 'refresh' }), // a refresh token is not an access token
      'not-a-jwt',
    ];
    for (const token of tokens) {
      const res = await send(env, { token, path: '/me' });
      expect(res.status).toBe(401);
    }
    const res = await app.request(`${API}/api/v1/health`, { headers: { 'CF-Connecting-IP': IP, Authorization: 'Basic abc' } }, env);
    expect(res.status).toBe(200);
    expect(calls.map((c) => c.binding)).toEqual(Array(5).fill('UNICOU_API_READ_LIMIT'));
    expect(new Set(calls.map((c) => c.key))).toEqual(new Set([`ip:${IP}`]));
  });

  it('per-user budgets are independent of each other and of the shared IP', async () => {
    const { bindings } = fakeLimits({ UNICOU_API_USER_READ_LIMIT: 1, UNICOU_API_READ_LIMIT: 0 });
    const env = testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' });
    // The campus IP budget is spent, yet a signed-in student still gets through on their own budget.
    expect((await send(env)).status).toBe(429);
    expect((await send(env, { token: await accessToken('s1') })).status).toBe(200);
    expect((await send(env, { token: await accessToken('s1') })).status).toBe(429);
  });

  it('?v= cache bypass is counted against the same subject', async () => {
    const { calls, bindings } = fakeLimits();
    const env = testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' });
    await send(env, { token: await accessToken('s2'), path: '/health?v=1' });
    expect(calls).toEqual([
      { binding: 'UNICOU_API_USER_READ_LIMIT', key: 'u:s2' },
      { binding: 'UNICOU_CACHE_BYPASS_LIMIT', key: 'u:s2' },
    ]);
  });
});

function harness(setUser?: string) {
  const h = new Hono<AppEnv>();
  if (setUser !== undefined) {
    h.use('*', async (c, next) => {
      c.set('userId', setUser);
      await next();
    });
  }
  h.post('/join', platformRateLimit('join', '10/min'), (c) => c.json({ ok: true }));
  h.post('/export', rateLimit('export', { limit: 2, windowMs: 3_600_000 }), (c) => c.json({ ok: true }));
  h.post('/code/:ok', outcomeLimit('code', { limit: 2, windowMs: 600_000 }), (c) =>
    c.req.param('ok') === '1' ? c.json({ ok: true }) : c.json({ ok: false }, 400),
  );
  h.onError(errorHandler);
  return h;
}

describe('platformRateLimit (layer 2)', () => {
  it('keys by scope and user id, falling back to IP', async () => {
    const { calls, bindings } = fakeLimits();
    const env = testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' });
    await harness('user-1').request('/join', { method: 'POST' }, env);
    await harness().request('/join', { method: 'POST', headers: { 'CF-Connecting-IP': '203.0.113.9' } }, env);
    expect(calls).toEqual([
      { binding: 'UNICOU_LIMIT_10_PER_MIN', key: 'join:u:user-1' },
      { binding: 'UNICOU_LIMIT_10_PER_MIN', key: 'join:ip:203.0.113.9' },
    ]);
  });
});

describe('rateLimit / outcomeLimit (layer 3, RateLimiter DO)', () => {
  const env = testEnv({ RATE_LIMIT_IN_TEST: '1' });

  it('rateLimit counts every request and returns 429 with the remaining window', async () => {
    const h = harness(`u-${crypto.randomUUID()}`);
    expect((await h.request('/export', { method: 'POST' }, env)).status).toBe(200);
    expect((await h.request('/export', { method: 'POST' }, env)).status).toBe(200);
    const res = await h.request('/export', { method: 'POST' }, env);
    expect(res.status).toBe(429);
    const wait = Number(res.headers.get('Retry-After'));
    expect(wait).toBeGreaterThan(0);
    expect(wait).toBeLessThanOrEqual(3600);
  });

  it('outcomeLimit counts only failures and then blocks before the handler', async () => {
    const h = harness(`u-${crypto.randomUUID()}`);
    const send = async (ok: '0' | '1') => {
      const ctx = createExecutionContext();
      const res = await h.request(`/code/${ok}`, { method: 'POST' }, env, ctx);
      await waitOnExecutionContext(ctx);
      return res.status;
    };
    expect(await send('1')).toBe(200);
    expect(await send('1')).toBe(200);
    expect(await send('1')).toBe(200); // successes never consume the budget
    expect(await send('0')).toBe(400);
    expect(await send('0')).toBe(400);
    expect(await send('1')).toBe(429); // budget spent: even a would-be success is refused
  });
});
