import { DOWN } from '../pg';
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import errorCodesFile from '../../error-codes.json';
import { app } from '../../src/app';
import type { Env } from '../../src/env';
import { PUBLIC_POLICY } from '../../src/lib/policy';
import { configDocument } from '../../src/routes/system';
import { REGION_IDS, selectableTerms, termCalendars } from '../../src/services/courses/terms';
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

  it('a platform admin sees core and external checks and the deployment version', async () => {
    const admin = await createUser({ role: 'admin', adminScope: 'platform' });
    const body = await (
      await get('/health', testEnv(), await bearer(admin))
    ).json<{
      status: string;
      checks: { core: Record<string, string>; external: Record<string, string> };
      version: string;
    }>();
    // Core gates the status; external (UniAuth) is reported apart and is 'off' with local accounts in tests.
    expect(body).toMatchObject({
      status: 'ok',
      checks: { core: { d1: 'ok', kv: 'ok', migrations: 'ok' }, external: { uniauth: 'off' } },
    });
    expect(body).not.toHaveProperty('missing_migrations');
    expect(typeof body.version).toBe('string');
  });

  it('a platform admin sees production settings that are missing or placeholders; anonymous callers and a healthy config see none', async () => {
    const admin = await createUser({ role: 'admin', adminScope: 'platform' });
    const prod = (over: Partial<Env>) => testEnv({ ENVIRONMENT: 'production', AUTH_BACKEND: 'uniauth', APP_ORIGINS: '', ...over });
    const headers = await bearer(admin);
    const warned = await get('/health', prod({ AUTH_BACKEND: 'local' }), headers);
    expect(warned.status).toBe(200); // a warning never turns the probe into a failure
    const body = await warned.json<{ status: string; config_warnings: string[] }>();
    expect(body.status).toBe('ok');
    expect(body.config_warnings).toHaveLength(1);
    expect(body.config_warnings[0]).toContain('AUTH_BACKEND');
    expect(await (await get('/health', prod({ AUTH_BACKEND: 'local' }))).json()).toEqual({ status: 'ok' });
    expect(await (await get('/health', prod({}), headers)).json()).not.toHaveProperty('config_warnings');
    expect(await (await get('/health', testEnv(), headers)).json()).not.toHaveProperty('config_warnings');
  });

  it('anonymous probes share one healthy answer for a short while; a platform admin always gets the live checks', async () => {
    const e = (over: Partial<Env> = {}) => testEnv({ RATE_LIMIT_IN_TEST: '1', ...over });
    const broken = { connectionString: DOWN } as unknown as Hyperdrive;
    const first = await get('/health', e());
    expect(first.status).toBe(200);
    expect(first.headers.get('Cache-Control')).toBe('no-store');
    // The database is gone, but the anonymous answer is the stored one.
    const cached = await get('/health', e({ UNICOU_DB: broken }));
    expect(cached.status).toBe(200);
    expect(cached.headers.get('X-Edge-Cache')).toBe('hit');
    const admin = await createUser({ role: 'admin', adminScope: 'platform' });
    const live = await get('/health', e(), await bearer(admin));
    expect(live.headers.get('X-Edge-Cache')).toBeNull(); // never the shared copy
    expect(await live.json()).toMatchObject({
      status: 'ok',
      checks: { core: { d1: 'ok', kv: 'ok', migrations: 'ok' }, external: { uniauth: 'off' } },
    });
  });

  it('returns 503 degraded when D1 fails', async () => {
    const brokenDb = { connectionString: DOWN } as unknown as Hyperdrive;
    const res = await get('/health', testEnv({ UNICOU_DB: brokenDb }));
    expect(res.status).toBe(503);
    expect(await res.json()).toEqual({ status: 'degraded' });
  });
});

describe('GET /api/v1/config', () => {
  it('the kept term calendars are made again when a term ends, or for an earlier time', () => {
    const fresh = (at: number) => REGION_IDS.map((id) => ({ id, ...selectableTerms(id, at) }));
    const feb = Date.UTC(2027, 0, 31, 16); // 1 February 2027 in Taipei
    for (const at of [feb - 1, feb, feb - 1, Date.UTC(2027, 8, 1)]) expect(termCalendars(at)).toEqual(fresh(at));
  });

  it('serves public config with the policy subset and public cache headers', async () => {
    const res = await get('/config');
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('public, max-age=300, stale-while-revalidate=3600');
    const body = await res.json<Record<string, unknown>>();
    expect(body).toMatchObject({ api_version: 'v1', web_auth_mode: 'cookie', min_app_version: '0.0.0' });
    expect(body.policy).toEqual(JSON.parse(JSON.stringify(PUBLIC_POLICY)));
    expect(body).not.toHaveProperty('turnstile_site_key');
    // SDD §22.75: every region's current and next term.
    expect(body.terms).toEqual(REGION_IDS.map((id) => ({ id, ...selectableTerms(id, Date.now()) })));
  });

  it('offers the password form with local accounts only, and never in production', () => {
    const offered = (over: Partial<Env>) => configDocument(testEnv(over)).password_sign_in;
    expect(offered({})).toBe(true);
    expect(offered({ AUTH_BACKEND: 'uniauth' })).toBe(false);
    expect(offered({ ENVIRONMENT: 'production' })).toBe(false);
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

  it('counts the statements the request really sent to Postgres', async () => {
    const points: AnalyticsEngineDataPoint[] = [];
    const env = testEnv({
      UNICOU_API_METRICS: { writeDataPoint: (p?: AnalyticsEngineDataPoint) => p && points.push(p) },
    });
    await get('/health', env);
    await get('/status', env);
    // /health sends two statements: the Postgres ping and the schema_migrations check (KV and the
    // UniAuth ping are not Postgres; anonymous answers are edge-cached, so this is per cache window).
    // /status reads more than that.
    expect(points[0]?.doubles?.[1]).toBe(2);
    expect(points[1]?.doubles?.[1]).toBeGreaterThan(1);
  });
});
