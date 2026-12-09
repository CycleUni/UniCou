import { afterEach, describe, expect, it, vi } from 'vitest';
import { app } from '../../src/app';
import { testEnv } from '../helpers/app';

const API = 'https://unicou-api.acct.workers.dev';
const APP = 'https://unicou-app.acct.workers.dev';
const env = testEnv({ ENVIRONMENT: 'staging', APP_ORIGINS: APP, WEB_AUTH_MODE: 'cookie' });
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

afterEach(() => vi.restoreAllMocks());

describe('X-Request-Id', () => {
  it('generates a UUID on success, 404 and preflight responses', async () => {
    const ok = await app.request(`${API}/api/v1/health`, {}, env);
    const missing = await app.request(`${API}/api/v1/missing`, {}, env);
    const pre = await app.request(
      `${API}/api/v1/health`,
      { method: 'OPTIONS', headers: { Origin: APP, 'Access-Control-Request-Method': 'POST' } },
      env,
    );
    for (const res of [ok, missing, pre]) expect(res.headers.get('X-Request-Id')).toMatch(UUID);
    expect(ok.headers.get('X-Request-Id')).not.toBe(missing.headers.get('X-Request-Id'));
  });

  it('keeps a well-formed client id', async () => {
    const res = await app.request(`${API}/api/v1/health`, { headers: { 'X-Request-Id': 'abc-123_DEF=' } }, env);
    expect(res.headers.get('X-Request-Id')).toBe('abc-123_DEF=');
  });

  it('replaces client ids that are too long or contain unsafe characters (log injection)', async () => {
    for (const bad of ['a'.repeat(256), 'ok id', 'x"},{"level":"fatal', 'a;b']) {
      const res = await app.request(`${API}/api/v1/health`, { headers: { 'X-Request-Id': bad } }, env);
      expect(res.headers.get('X-Request-Id')).toMatch(UUID);
    }
  });

  it('is readable cross-origin (exposed) and does not disturb the security headers', async () => {
    const res = await app.request(`${API}/api/v1/health`, { headers: { Origin: APP } }, env);
    expect(res.headers.get('Access-Control-Expose-Headers')).toContain('X-Request-Id');
    expect(res.headers.get('X-Request-Id')).toMatch(UUID);
    expect(res.headers.get('X-Content-Type-Options')).toBe('nosniff');
    expect(res.headers.get('Strict-Transport-Security')).not.toBeNull();
  });

  it('writes request_id into the per-request log line', async () => {
    const spy = vi.spyOn(console, 'log').mockImplementation(() => undefined);
    const res = await app.request(`${API}/api/v1/health`, { headers: { 'X-Request-Id': 'trace-1' } }, env);
    expect(res.headers.get('X-Request-Id')).toBe('trace-1');
    const lines = spy.mock.calls.map((c) => JSON.parse(String(c[0])) as Record<string, unknown>);
    expect(lines.some((l) => l.request_id === 'trace-1' && l.route === '/api/v1/health')).toBe(true);
  });
});
