import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import errorCodesFile from '../../error-codes.json';
import { app } from '../../src/app';
import type { Env } from '../../src/env';
import { PUBLIC_POLICY } from '../../src/lib/policy';
import { API, testEnv } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';

async function get(path: string, env: Env = testEnv(), headers: Record<string, string> = {}) {
  const ctx = createExecutionContext();
  const res = await app.request(`${API}/api/v1${path}`, { headers }, env, ctx);
  await waitOnExecutionContext(ctx);
  return res;
}

describe('GET /api/v1/health', () => {
  it('anonymous callers get only the status; no dependency checks or version', async () => {
    const res = await get('/health');
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('no-store');
    expect(await res.json()).toEqual({ status: 'ok' });
    const student = await createUser();
    expect(await (await get('/health', testEnv(), await bearer(student))).json()).toEqual({ status: 'ok' });
  });

  it('a stale or malformed credential does not break the probe (anonymous answer)', async () => {
    const u = await createUser();
    for (const h of [await bearer(u, { ttl: -1 }), { Authorization: 'Basic abc' }, { Authorization: 'Bearer garbage' }]) {
      const res = await get('/health', testEnv(), h);
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ status: 'ok' });
    }
  });

  it('a platform admin sees D1, KV and the deployment version', async () => {
    const admin = await createUser({ role: 'admin', adminScope: 'platform' });
    const body = await (
      await get('/health', testEnv(), await bearer(admin))
    ).json<{
      status: string;
      checks: Record<string, string>;
      version: string;
    }>();
    expect(body).toMatchObject({ status: 'ok', checks: { d1: 'ok', kv: 'ok' } });
    expect(typeof body.version).toBe('string');
  });

  it('returns 503 degraded when D1 fails', async () => {
    const brokenDb = { prepare: () => ({ first: () => Promise.reject(new Error('d1 down')) }) } as unknown as D1Database;
    const res = await get('/health', testEnv({ UNICOU_DB: brokenDb }));
    expect(res.status).toBe(503);
    expect(await res.json()).toEqual({ status: 'degraded' });
  });
});

describe('GET /api/v1/config', () => {
  it('serves public config with the policy subset and public cache headers', async () => {
    const res = await get('/config');
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('public, max-age=300, stale-while-revalidate=3600');
    const body = await res.json<Record<string, unknown>>();
    expect(body).toMatchObject({ api_version: 'v1', web_auth_mode: 'cookie', min_app_version: '0.0.0' });
    expect(body.policy).toEqual(JSON.parse(JSON.stringify(PUBLIC_POLICY)));
    expect(typeof body.turnstile_site_key).toBe('string');
  });

  it('never leaks secrets', async () => {
    const res = await get('/config');
    const text = await res.text();
    expect(text).not.toContain('test-secret-key');
    expect(text).not.toMatch(/SECRET|SENTRY/);
  });
});

describe('GET /api/v1/error-codes', () => {
  it('matches the committed error-codes.json', async () => {
    const res = await get('/error-codes');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual(errorCodesFile);
  });

  it('every code follows <domain>.err<Name> with a real HTTP status', () => {
    for (const { code, status } of errorCodesFile.codes) {
      expect(code).toMatch(/^[a-z][a-zA-Z]*\.err[A-Z][A-Za-z0-9]*$/);
      expect(status).toBeGreaterThanOrEqual(400);
      expect(status).toBeLessThan(600);
    }
  });
});

describe('observability', () => {
  it('writes one Analytics Engine point per request with route, method, status class and error code', async () => {
    const points: AnalyticsEngineDataPoint[] = [];
    const env = testEnv({
      UNICOU_API_METRICS: { writeDataPoint: (p?: AnalyticsEngineDataPoint) => p && points.push(p) },
    });
    await get('/health', env);
    await get('/missing', env);
    expect(points[0]?.blobs).toEqual(['/api/v1/health', 'GET', '2xx', '']);
    expect(points[1]?.blobs).toEqual(['(unmatched)', 'GET', '4xx', 'common.errNotFound']);
    expect(points[0]?.doubles?.[0]).toBeGreaterThanOrEqual(0);
  });
});
