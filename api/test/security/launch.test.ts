/** M4-B07: SDD §7 launch checks that can be asserted in code. */
import { describe, expect, it } from 'vitest';
import wranglerRaw from '../../wrangler.jsonc?raw';
import { app } from '../../src/app';
import { ATTEND_CODE_INFO } from '../../src/lib/attendCode';
import { jwtInfo, TOKEN_TYPES } from '../../src/lib/jwt';
import { POLICY } from '../../src/lib/policy';
import { COOKIE_ACCESS, COOKIE_ACCESS_HINT, COOKIE_REFRESH, COOKIE_SESSION_HINT, REFRESH_COOKIE_PATH } from '../../src/lib/session';
import { testEnv } from '../helpers/app';

function parseJsonc(text: string): Record<string, unknown> {
  let out = '';
  let inStr = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i] ?? '';
    if (inStr) {
      out += ch;
      if (ch === '\\') out += text[++i] ?? '';
      else if (ch === '"') inStr = false;
    } else if (ch === '"') {
      inStr = true;
      out += ch;
    } else if (ch === '/' && text[i + 1] === '/') {
      while (i < text.length && text[i] !== '\n') i++;
    } else out += ch;
  }
  return JSON.parse(out.replace(/,(\s*[}\]])/g, '$1')) as Record<string, unknown>;
}

type Scope = { vars: Record<string, string>; ratelimits: { name: string; simple: { limit: number; period: number } }[] };
const cfg = parseJsonc(wranglerRaw) as Scope & { env: Record<string, Scope> };

describe('tokens and cookies (SDD §6.3, §6.4)', () => {
  it('every HKDF info string carries the unicou/v1/ prefix (never UniBooks keys)', () => {
    for (const t of TOKEN_TYPES) expect(jwtInfo(t)).toMatch(/^unicou\/v1\/jwt\//);
    expect(ATTEND_CODE_INFO).toBe('unicou/v1/attend-code');
  });

  it('cookie names and the refresh path match the SDD', () => {
    expect([COOKIE_ACCESS, COOKIE_REFRESH, COOKIE_SESSION_HINT, COOKIE_ACCESS_HINT]).toEqual([
      '__Host-uc_at',
      '__Secure-uc_rt',
      'uc_session',
      'uc_access',
    ]);
    expect(REFRESH_COOKIE_PATH).toBe('/api/v1/auth/');
  });

  it('a short SECRET_KEY fails closed (503) instead of signing with a weak key', async () => {
    const res = await app.request(
      'http://localhost:8787/api/v1/auth/refresh',
      { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ refresh_token: 'x.y.z' }) },
      testEnv({ SECRET_KEY: 'short' }),
    );
    expect(res.status).toBe(503);
  });
});

describe('deployed configuration (SDD §4.3, §18.1)', () => {
  const envs = Object.entries(cfg.env);
  it('production never enables smoke endpoints; staging may', () => {
    for (const [name, e] of envs) if (name.startsWith('production')) expect(e.vars.SMOKE_ENABLED, name).toBe('0');
  });

  it('CORS allowlists are exact https origins; D-phase envs have none; cookie auth in D phase', () => {
    for (const [name, e] of envs) {
      const origins = e.vars.APP_ORIGINS?.split(',').filter(Boolean) ?? [];
      for (const o of origins) expect(o, name).toMatch(/^https:\/\/[^*/]+$/);
      if (name.endsWith('-domain')) {
        expect(origins, name).toEqual([]);
        expect(e.vars.WEB_AUTH_MODE, name).toBe('cookie');
      }
    }
  });

  it('no secret is configured as a plain var', () => {
    const secrets = ['SECRET_KEY', 'TURNSTILE_SECRET', 'EMAIL_API_KEY', 'EMAIL_API_SECRET', 'FCM_SERVICE_ACCOUNT', 'SENTRY_DSN'];
    for (const scope of [cfg, ...envs.map(([, e]) => e)]) for (const s of secrets) expect(scope.vars).not.toHaveProperty(s);
  });

  it('rate-limit bindings carry the policy values', () => {
    for (const [name, e] of envs) {
      const byName = Object.fromEntries(e.ratelimits.map((r) => [r.name, r.simple]));
      expect(byName.API_READ_LIMIT, name).toEqual({ limit: POLICY.API_READ_LIMIT.limit, period: 60 });
      expect(byName.API_WRITE_LIMIT, name).toEqual({ limit: POLICY.API_WRITE_LIMIT.limit, period: 60 });
      expect(byName.CACHE_BYPASS_LIMIT, name).toEqual({ limit: POLICY.CACHE_BYPASS_LIMIT.limit, period: 60 });
    }
  });
});

describe('responses (SDD §7 #17, #31)', () => {
  it('JSON responses carry the API CSP and frame protections; 500s never leak internals in production', async () => {
    const res = await app.request('http://localhost:8787/api/v1/health', {}, testEnv());
    expect(res.headers.get('Content-Security-Policy')).toBe("default-src 'none'; frame-ancestors 'none'");
    expect(res.headers.get('X-Frame-Options')).toBe('DENY');
    expect(res.headers.get('Strict-Transport-Security')).toMatch(/max-age=\d+/);
    const prod = await app.request(
      'http://localhost:8787/api/v1/nope',
      {},
      testEnv({ ENVIRONMENT: 'production', API_ORIGIN: 'https://api.example', APP_ORIGINS: '' }),
    );
    const body = await prod.text();
    expect(body).not.toMatch(/stack|at .*\.ts/);
  });

  it('nothing outside /api/v1 is served', async () => {
    for (const p of ['/', '/index.html', '/api', '/.env', '/wrangler.jsonc'])
      expect((await app.request(`http://localhost:8787${p}`, {}, testEnv())).status, p).toBe(404);
  });
});
