import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { testEnv } from '../helpers/app';

const API = 'https://unicou-api.acct.workers.dev';
const APP = 'https://unicou-app.acct.workers.dev';
const wEnv = testEnv({ ENVIRONMENT: 'staging', APP_ORIGINS: APP, WEB_AUTH_MODE: 'cookie' });
const bearerEnv = testEnv({ ENVIRONMENT: 'staging', APP_ORIGINS: APP, WEB_AUTH_MODE: 'bearer' });
const dEnv = testEnv({ ENVIRONMENT: 'production', APP_ORIGINS: '', WEB_AUTH_MODE: 'cookie' });

const accessControl = (h: Headers) => [...h.keys()].filter((k) => k.startsWith('access-control-'));
const preflight = (origin: string, env = wEnv) =>
  app.request(`${API}/api/v1/health`, { method: 'OPTIONS', headers: { Origin: origin, 'Access-Control-Request-Method': 'POST' } }, env);

describe('CORS preflight (SDD §6.8.2)', () => {
  it('answers an allowlisted preflight with exact headers (cookie mode)', async () => {
    const res = await preflight(APP);
    expect(res.status).toBe(204);
    const h = res.headers;
    expect(h.get('Access-Control-Allow-Origin')).toBe(APP);
    expect(h.get('Access-Control-Allow-Credentials')).toBe('true');
    expect(h.get('Access-Control-Allow-Methods')).toBe('GET, POST, PUT, PATCH, DELETE');
    // Authorization too: the upload PUT carries `Authorization: Upload <token>` even in cookie mode.
    expect(h.get('Access-Control-Allow-Headers')).toBe(
      'Content-Type, Idempotency-Key, Authorization, X-Guest-Token, X-UniCou-App, X-SafeExamBrowser-RequestHash, X-SafeExamBrowser-ConfigKeyHash, X-UniCou-Seb-Page, X-UniCou-Seb-Config-Key, X-UniCou-Seb-Browser-Key',
    );
    expect(h.get('Access-Control-Max-Age')).toBe('600');
    expect(h.get('Vary')).toContain('Origin');
    // No request-id header: error monitoring is external (Sentry), nothing is correlated per request.
    expect(h.get('X-Request-Id')).toBeNull();
  });

  it('bearer mode allows Authorization and omits credentials', async () => {
    const res = await preflight(APP, bearerEnv);
    expect(res.status).toBe(204);
    expect(res.headers.get('Access-Control-Allow-Headers')).toContain('Authorization');
    expect(res.headers.get('Access-Control-Allow-Credentials')).toBeNull();
  });

  it('404s a preflight from a non-allowlisted origin with no Access-Control-* headers', async () => {
    const res = await preflight('https://evil.acct.workers.dev');
    expect(res.status).toBe(404);
    expect(accessControl(res.headers)).toEqual([]);
  });

  it('with an empty allowlist every OPTIONS is 404 without Access-Control-*', async () => {
    for (const origin of [APP, API]) {
      const res = await preflight(origin, dEnv);
      expect(res.status).toBe(404);
      expect(accessControl(res.headers)).toEqual([]);
    }
    const bare = await app.request(`${API}/api/v1/health`, { method: 'OPTIONS' }, dEnv);
    expect(bare.status).toBe(404);
  });
});

describe('CORS on actual responses', () => {
  it('decorates allowlisted responses and exposes the documented headers', async () => {
    const res = await app.request(`${API}/api/v1/health`, { headers: { Origin: APP } }, wEnv);
    expect(res.status).toBe(200);
    expect(res.headers.get('Access-Control-Allow-Origin')).toBe(APP);
    expect(res.headers.get('Access-Control-Allow-Credentials')).toBe('true');
    expect(res.headers.get('Access-Control-Expose-Headers')).toBe('Retry-After, X-Cache-Version, Idempotent-Replayed');
    expect(res.headers.get('Vary')).toContain('Origin');
  });

  it('adds CORS headers to error responses too (404, 403)', async () => {
    const notFound = await app.request(`${API}/api/v1/missing`, { headers: { Origin: APP } }, wEnv);
    expect(notFound.status).toBe(404);
    expect(notFound.headers.get('Access-Control-Allow-Origin')).toBe(APP);

    const forbidden = await app.request(
      `${API}/api/v1/health`,
      { method: 'POST', headers: { Origin: APP, 'Sec-Fetch-Site': 'cross-site' } },
      wEnv,
    );
    expect(forbidden.status).toBe(403);
    expect(forbidden.headers.get('Access-Control-Allow-Origin')).toBe(APP);
  });

  it('sends no Access-Control-* when the allowlist is empty, and no Vary either', async () => {
    const res = await app.request(`${API}/api/v1/health`, { headers: { Origin: APP } }, dEnv);
    expect(accessControl(res.headers)).toEqual([]);
    expect(res.headers.get('Vary')).toBeNull();
  });

  it('keeps Vary: Origin on non-matching responses so caches do not mix origins', async () => {
    const res = await app.request(`${API}/api/v1/health`, { headers: { Origin: 'https://evil.example' } }, wEnv);
    expect(accessControl(res.headers)).toEqual([]);
    expect(res.headers.get('Vary')).toContain('Origin');
  });

  it('never answers with a wildcard', async () => {
    const res = await app.request(`${API}/api/v1/health`, { headers: { Origin: APP } }, wEnv);
    expect(res.headers.get('Access-Control-Allow-Origin')).not.toBe('*');
  });
});
