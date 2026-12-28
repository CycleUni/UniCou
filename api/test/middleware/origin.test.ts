import { Hono } from 'hono';
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import type { AppEnv } from '../../src/env';
import { parseOriginConfig } from '../../src/lib/origins';
import { errorHandler } from '../../src/middleware/error';
import { judgeOrigin, sameOriginGuard } from '../../src/middleware/origin';
import { testEnv } from '../helpers/app';

const API = 'https://unicou-api.acct.workers.dev';
const APP = 'https://unicou-app.acct.workers.dev';
const SIBLING = 'https://evil.acct.workers.dev';

const cfg = parseOriginConfig({
  ENVIRONMENT: 'staging',
  APP_ORIGINS: APP,
  SMOKE_ENABLED: '0',
});
const sameOriginCfg = parseOriginConfig({
  ENVIRONMENT: 'production',
  APP_ORIGINS: '',
  SMOKE_ENABLED: '0',
});

function req(method: string, headers: Record<string, string> = {}): Request {
  return new Request(`${API}/api/v1/x`, { method, headers });
}

describe('judgeOrigin (SDD §6.2 #4, §6.8.1)', () => {
  type Row = [string, string, Record<string, string>, typeof cfg, 'pass' | 'forbidden'];
  const rows: Row[] = [
    ['safe GET without headers', 'GET', {}, cfg, 'pass'],
    ['safe GET from a foreign origin', 'GET', { Origin: 'https://evil.example', 'Sec-Fetch-Site': 'cross-site' }, cfg, 'pass'],
    ['POST from native client (no Origin / Sec-Fetch-*)', 'POST', {}, cfg, 'pass'],
    ['POST same-origin', 'POST', { Origin: API, 'Sec-Fetch-Site': 'same-origin' }, cfg, 'pass'],
    ['POST same-origin without APP_ORIGINS', 'POST', { Origin: API, 'Sec-Fetch-Site': 'same-origin' }, sameOriginCfg, 'pass'],
    ['POST Sec-Fetch-Site none (user-initiated)', 'POST', { 'Sec-Fetch-Site': 'none' }, cfg, 'pass'],
    ['POST same-site from the App origin', 'POST', { Origin: APP, 'Sec-Fetch-Site': 'same-site' }, cfg, 'pass'],
    ['POST same-site from a sibling workers.dev Worker', 'POST', { Origin: SIBLING, 'Sec-Fetch-Site': 'same-site' }, cfg, 'forbidden'],
    ['POST same-site with Origin = the request origin', 'POST', { Origin: API, 'Sec-Fetch-Site': 'same-site' }, cfg, 'forbidden'],
    ['POST same-site without Origin', 'POST', { 'Sec-Fetch-Site': 'same-site' }, cfg, 'forbidden'],
    ['POST Origin: null', 'POST', { Origin: 'null' }, cfg, 'forbidden'],
    ['POST Origin with trailing slash', 'POST', { Origin: `${APP}/` }, cfg, 'forbidden'],
    ['POST Origin case variant', 'POST', { Origin: APP.toUpperCase() }, cfg, 'forbidden'],
    ['POST Origin over http', 'POST', { Origin: APP.replace('https', 'http') }, cfg, 'forbidden'],
    ['POST allowed Origin, no Sec-Fetch-Site (older browser)', 'POST', { Origin: APP }, cfg, 'pass'],
    ['POST cross-site', 'POST', { Origin: APP, 'Sec-Fetch-Site': 'cross-site' }, cfg, 'forbidden'],
    [
      'POST cross-site with a Bearer token',
      'POST',
      { Origin: APP, 'Sec-Fetch-Site': 'cross-site', Authorization: 'Bearer abc' },
      cfg,
      'forbidden',
    ],
    ['POST unknown Sec-Fetch-Site value', 'POST', { 'Sec-Fetch-Site': 'weird' }, cfg, 'forbidden'],
    [
      'D phase: same-site App origin is not whitelisted',
      'POST',
      { Origin: APP, 'Sec-Fetch-Site': 'same-site' },
      sameOriginCfg,
      'forbidden',
    ],
    ['D phase: same-origin', 'POST', { Origin: API, 'Sec-Fetch-Site': 'same-origin' }, sameOriginCfg, 'pass'],
    ['WS upgrade (GET) from App origin', 'GET', { Upgrade: 'websocket', Origin: APP, 'Sec-Fetch-Site': 'same-site' }, cfg, 'pass'],
    [
      'WS upgrade (GET) from sibling origin',
      'GET',
      { Upgrade: 'websocket', Origin: SIBLING, 'Sec-Fetch-Site': 'same-site' },
      cfg,
      'forbidden',
    ],
    ['WS upgrade from native client (no Origin)', 'GET', { Upgrade: 'websocket' }, cfg, 'pass'],
    ['DELETE same-site from App', 'DELETE', { Origin: APP, 'Sec-Fetch-Site': 'same-site' }, cfg, 'pass'],
    ['PATCH from foreign origin', 'PATCH', { Origin: 'https://evil.example', 'Sec-Fetch-Site': 'cross-site' }, cfg, 'forbidden'],
  ];
  it.each(rows)('%s', (_name, method, headers, config, expected) => {
    expect(judgeOrigin(req(method, headers), config)).toBe(expected);
  });
});

describe('judgeOrigin: public play (no cookies, so no CSRF)', () => {
  const at = (path: string, origin: string) =>
    new Request(`${API}/api/v1${path}`, { method: 'POST', headers: { Origin: origin, 'Sec-Fetch-Site': 'cross-site' } });
  it('passes cross-site from the App', () => {
    expect(judgeOrigin(at('/public/join', APP), cfg)).toBe('pass');
    expect(judgeOrigin(at('/public/activities/a/responses', APP), cfg)).toBe('pass');
  });
  it('still refuses foreign origins and other paths', () => {
    expect(judgeOrigin(at('/public/join', 'https://evil.example'), cfg)).toBe('forbidden');
    expect(judgeOrigin(at('/activities/a/responses', APP), cfg)).toBe('forbidden');
  });
});

describe('sameOriginGuard middleware', () => {
  const h = new Hono<AppEnv>();
  h.use('*', sameOriginGuard());
  h.post('/w', (c) => c.json({ ok: true }));
  h.onError(errorHandler);

  const env = testEnv({ ENVIRONMENT: 'staging', APP_ORIGINS: APP });

  it('returns 403 common.errForbiddenOrigin for a disallowed write', async () => {
    const res = await h.request(`${API}/w`, { method: 'POST', headers: { Origin: SIBLING, 'Sec-Fetch-Site': 'same-site' } }, env);
    expect(res.status).toBe(403);
    expect((await res.json<{ error: { code: string } }>()).error.code).toBe('common.errForbiddenOrigin');
  });

  it('lets an allowed write through', async () => {
    const res = await h.request(`${API}/w`, { method: 'POST', headers: { Origin: APP, 'Sec-Fetch-Site': 'same-site' } }, env);
    expect(res.status).toBe(200);
  });

  it('refuses writes that reached the Worker over plain http outside development / test', async () => {
    const plain = API.replace('https:', 'http:');
    const res = await h.request(`${plain}/w`, { method: 'POST', headers: { Origin: plain, 'Sec-Fetch-Site': 'same-origin' } }, env);
    expect(res.status).toBe(403);
  });

  it('is mounted on /api/v1/* of the real app', async () => {
    const res = await app.request(`${API}/api/v1/health`, { method: 'POST', headers: { Origin: SIBLING } }, env);
    expect(res.status).toBe(403);
  });
});
