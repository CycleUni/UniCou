/** SDD §17.1 必測情境 — CORS／Origin allowlist edge cases, end to end through the real app. */
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { testEnv } from '../helpers/app';

const API = 'https://unicou-api.acct.workers.dev';
const APP = 'https://unicou-app.acct.workers.dev';
const env = testEnv({ ENVIRONMENT: 'staging', API_ORIGIN: API, APP_ORIGINS: APP });

const NOT_ALLOWED = [
  ['sibling *.workers.dev Worker', 'https://other.acct.workers.dev'],
  ['null origin', 'null'],
  ['trailing slash', `${APP}/`],
  ['double trailing slash', `${APP}//`],
  ['upper-case variant', 'https://UNICOU-APP.acct.workers.dev'],
  ['http scheme', 'http://unicou-app.acct.workers.dev'],
  ['suffix attack', 'https://unicou-app.acct.workers.dev.evil.example'],
  ['prefix attack', 'https://evil-unicou-app.acct.workers.dev'],
  ['explicit port', 'https://unicou-app.acct.workers.dev:8443'],
] as const;

describe('non-allowlisted origins get no CORS and their writes are 403', () => {
  it.each(NOT_ALLOWED)('%s', async (_name, origin) => {
    const read = await app.request(`${API}/api/v1/health`, { headers: { Origin: origin } }, env);
    expect(read.headers.get('Access-Control-Allow-Origin')).toBeNull();

    const write = await app.request(
      `${API}/api/v1/health`,
      { method: 'POST', headers: { Origin: origin, 'Sec-Fetch-Site': 'same-site' } },
      env,
    );
    expect(write.status).toBe(403);
    expect(write.headers.get('Access-Control-Allow-Origin')).toBeNull();
  });
});

describe('same-site requests', () => {
  it('blocks Sec-Fetch-Site: same-site when Origin is not allowlisted', async () => {
    const res = await app.request(
      `${API}/api/v1/health`,
      { method: 'POST', headers: { Origin: 'https://other.acct.workers.dev', 'Sec-Fetch-Site': 'same-site' } },
      env,
    );
    expect(res.status).toBe(403);
  });

  it('lets the allowlisted App write through (reaches routing → 404 for an unknown POST)', async () => {
    const res = await app.request(`${API}/api/v1/health`, { method: 'POST', headers: { Origin: APP, 'Sec-Fetch-Site': 'same-site' } }, env);
    expect(res.status).toBe(404);
    expect(res.headers.get('Access-Control-Allow-Origin')).toBe(APP);
  });
});

describe('WebSocket upgrade uses the same allowlist', () => {
  it('403s an upgrade from a non-allowlisted origin', async () => {
    const res = await app.request(
      `${API}/api/v1/courses/x/live/ws`,
      { headers: { Upgrade: 'websocket', Origin: 'https://other.acct.workers.dev' } },
      env,
    );
    expect(res.status).toBe(403);
  });
});

describe('startup checks', () => {
  it.each(['*', `https://*.acct.workers.dev`, `${APP},*`])('refuses to serve with APP_ORIGINS=%s', async (value) => {
    const res = await app.request(
      `${API}/api/v1/health`,
      { headers: { Origin: APP } },
      testEnv({ ENVIRONMENT: 'staging', API_ORIGIN: API, APP_ORIGINS: value }),
    );
    expect(res.status).toBe(503);
    expect(res.headers.get('Access-Control-Allow-Origin')).toBeNull();
  });

  it('refuses APP_ORIGINS equal to API_ORIGIN', async () => {
    const res = await app.request(`${API}/api/v1/health`, {}, testEnv({ ENVIRONMENT: 'staging', API_ORIGIN: API, APP_ORIGINS: API }));
    expect(res.status).toBe(503);
  });
});
