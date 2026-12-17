import { d1 } from '../pg';
/** Sign-in, /auth/refresh and /auth/reauth limits: bindings per IP / refresh family / user, no DO before Turnstile. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import type { Env } from '../../src/env';
import { signJwt } from '../../src/lib/jwt';
import { POLICY } from '../../src/lib/policy';
import { nowSeconds } from '../../src/lib/time';
import { limiterStub } from '../../src/middleware/rateLimit';
import { issueSession } from '../../src/services/accounts/sessions';
import { call, errCode, testEnv } from '../helpers/app';
import { createUser } from '../helpers/fixtures';

type Call = { binding: string; key: string };
const NAMES = [
  'UNICOU_API_READ_LIMIT',
  'UNICOU_API_WRITE_LIMIT',
  'UNICOU_API_USER_READ_LIMIT',
  'UNICOU_API_USER_WRITE_LIMIT',
  'UNICOU_CACHE_BYPASS_LIMIT',
  'UNICOU_LIMIT_10_PER_MIN',
  'UNICOU_LIMIT_30_PER_MIN',
  'UNICOU_LIMIT_60_PER_MIN',
  'UNICOU_LIMIT_120_PER_MIN',
  'UNICOU_LIMIT_300_PER_MIN',
  'UNICOU_LIMIT_6000_PER_MIN',
] as const;

/** Limits on, with fake Rate Limiting bindings that refuse a key once its `budget` is spent. */
function limitedEnv(budget: (c: Call) => number = () => Infinity) {
  const calls: Call[] = [];
  const used = new Map<string, number>();
  const bindings = Object.fromEntries(
    NAMES.map((binding) => [
      binding,
      {
        limit: ({ key }: { key: string }) => {
          const c = { binding, key };
          calls.push(c);
          const id = `${binding}|${key}`;
          used.set(id, (used.get(id) ?? 0) + 1);
          return Promise.resolve({ success: (used.get(id) ?? 0) <= budget(c) });
        },
      },
    ]),
  ) as unknown as Pick<Env, (typeof NAMES)[number]>;
  return { calls, env: testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' }) };
}

const refresh = (e: Env, token: string, ip: string) =>
  call('POST', '/auth/refresh', { body: { refresh_token: token }, browser: false, env: e, headers: { 'CF-Connecting-IP': ip } });

describe('/auth/refresh limit', () => {
  it('a genuine refresh token is counted per refresh family on the 30/min binding', async () => {
    const { calls, env: e } = limitedEnv();
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'native');
    expect((await refresh(e, s.refreshToken, '198.51.100.20')).status).toBe(200);
    expect(calls.filter((c) => c.binding === 'UNICOU_LIMIT_30_PER_MIN')).toEqual([
      { binding: 'UNICOU_LIMIT_30_PER_MIN', key: `refresh:fam:${s.familyId}` },
    ]);
  });

  it('one family over budget is refused before rotation; other families on the same IP are unaffected', async () => {
    const u = await createUser();
    const a = await issueSession(env, u.id, 0, 'native');
    const b = await issueSession(env, u.id, 0, 'native');
    const { env: e } = limitedEnv((c) => (c.key === `refresh:fam:${a.familyId}` ? 0 : Infinity));
    const ip = '198.51.100.21';
    const res = await refresh(e, a.refreshToken, ip);
    expect(res.status).toBe(429);
    expect(await errCode(res)).toBe('common.errThrottled');
    const rows = await d1.prepare('SELECT COUNT(*) AS n FROM refresh_tokens WHERE family_id = ?').bind(a.familyId).first<{ n: number }>();
    expect(rows?.n).toBe(1); // not rotated
    expect((await refresh(e, b.refreshToken, ip)).status).toBe(200);
  });

  it('an expired but genuine refresh token still counts per family (and is then refused as revoked)', async () => {
    const { calls, env: e } = limitedEnv();
    const exp = nowSeconds() - 60;
    const token = await signJwt(
      env.SECRET_KEY,
      'refresh',
      'nobody',
      { fam: 'fam-expired', ck: 'native', fst: exp - 10, at: exp - 10 },
      { iat: exp - 10, exp },
    );
    expect((await refresh(e, token, '198.51.100.22')).status).toBe(401);
    expect(calls.map((c) => c.key)).toContain('refresh:fam:fam-expired');
  });

  it('an unattributable token (forged / malformed) is counted per IP on the 6000/min binding (POLICY.AUTH_IP_LIMIT)', async () => {
    const { calls, env: e } = limitedEnv();
    const ip = `198.51.100.${Math.floor(Math.random() * 200) + 30}`;
    const forged = await signJwt(
      'y'.repeat(40),
      'refresh',
      'u',
      { fam: 'chosen-family', ck: 'native', fst: 0, at: 0 },
      { ttlSeconds: 600 },
    );
    expect((await refresh(e, forged, ip)).status).toBe(401);
    expect((await refresh(e, 'garbage', ip)).status).toBe(401);
    expect(calls.filter((c) => c.binding === 'UNICOU_LIMIT_30_PER_MIN')).toEqual([]); // a forged fam claim picks nothing
    expect(calls.filter((c) => c.key === `refresh:ip:${ip}`)).toEqual([
      { binding: 'UNICOU_LIMIT_6000_PER_MIN', key: `refresh:ip:${ip}` },
      { binding: 'UNICOU_LIMIT_6000_PER_MIN', key: `refresh:ip:${ip}` },
    ]);
    const state = await limiterStub(env, `refresh:ip:${ip}`).peek(POLICY.AUTH_IP_LIMIT.limit, POLICY.AUTH_IP_LIMIT.windowMs);
    expect(state.count).toBe(0); // no Durable Object row
  });
});

describe('/auth/login limits', () => {
  const login = (e: Env, email: string, ip: string) =>
    call('POST', '/auth/login', {
      body: { email, password: 'wrong-password', client: 'native', turnstile_token: 'tok' },
      browser: false,
      env: e,
      headers: { 'CF-Connecting-IP': ip },
    });

  it('counts per IP and per (e-mail, IP) on bindings; a request Turnstile refuses never touches the failure DO', async () => {
    const { calls, env: e } = limitedEnv();
    const ip = '198.51.100.24';
    const email = `flood-${crypto.randomUUID()}@example.com`;
    const res = await login({ ...e, TURNSTILE_SECRET: '' }, email, ip); // no secret → Turnstile fails closed
    expect(await errCode(res)).toBe('auth.errTurnstileFailed');
    expect(calls).toContainEqual({ binding: 'UNICOU_LIMIT_6000_PER_MIN', key: `login:ip:${ip}` });
    expect(calls).toContainEqual({ binding: 'UNICOU_LIMIT_10_PER_MIN', key: `login-account:${email}|${ip}` });
    const fails = await limiterStub(env, `login-fail:${email}|${ip}`).peek(POLICY.LOGIN_FAIL_LIMIT.limit, POLICY.LOGIN_FAIL_LIMIT.windowMs);
    expect(fails.count).toBe(0);
  });

  it('an IP over its budget gets 429 before the body is read or Turnstile is called', async () => {
    const ip = '198.51.100.25';
    const { calls, env: e } = limitedEnv((c) => (c.key === `login:ip:${ip}` ? 0 : Infinity));
    const res = await login(e, 'someone@example.com', ip);
    expect(res.status).toBe(429);
    expect(calls.filter((c) => c.key.startsWith('login-account:'))).toEqual([]);
  });
});

describe('/auth/reauth limit', () => {
  it('is counted per user (10/min), not on the shared login-IP counter', async () => {
    const { calls, env: e } = limitedEnv();
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'native');
    await call('POST', '/auth/reauth', {
      body: {},
      browser: false,
      env: e,
      headers: { Authorization: `Bearer ${s.accessToken}`, 'CF-Connecting-IP': '198.51.100.23' },
    });
    expect(calls).toContainEqual({ binding: 'UNICOU_LIMIT_10_PER_MIN', key: `reauth:u:${u.id}` });
    expect(calls).toContainEqual({ binding: 'UNICOU_API_USER_WRITE_LIMIT', key: `u:${u.id}` });
  });
});
