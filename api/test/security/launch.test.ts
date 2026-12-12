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

type Binding = { binding?: string; name?: string };
type Config = {
  vars: Record<string, string>;
  env?: unknown;
  routes: { pattern: string; custom_domain?: boolean }[];
  ratelimits: { name: string; simple: { limit: number; period: number } }[];
  d1_databases: (Binding & { database_name: string })[];
  kv_namespaces: Binding[];
  r2_buckets: (Binding & { bucket_name: string })[];
  durable_objects: { bindings: Binding[] };
  queues: { producers: (Binding & { queue: string })[]; consumers: { queue: string; dead_letter_queue: string }[] };
  analytics_engine_datasets: (Binding & { dataset: string })[];
  assets: { binding: string; run_worker_first: string[] };
  version_metadata: Binding;
};
const cfg = parseJsonc(wranglerRaw) as Config;
// The staging environment: it repeats the shapes above under env.staging.
type Staging = {
  name: string;
  vars: Record<string, string>;
  d1_databases: { database_name: string }[];
  r2_buckets: { bucket_name: string }[];
  queues: { producers: { queue: string }[]; consumers: { queue: string; dead_letter_queue: string }[] };
  analytics_engine_datasets: { dataset: string }[];
  services: unknown[];
  ratelimits: { name: string; namespace_id: string }[];
};
const staging = (cfg as unknown as { env: { staging: Staging } }).env.staging;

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

describe('deployed configuration (SDD §4.2, §4.3)', () => {
  it('is one configuration, the production one (local dev overrides it with .dev.vars), plus the staging environment and nothing else', () => {
    expect(Object.keys((cfg as unknown as { env?: object }).env ?? {})).toEqual(['staging']);
    expect(cfg.vars.ENVIRONMENT).toBe('production');
    expect(cfg.vars.SMOKE_ENABLED).toBe('0');
  });

  it('env.staging never shares a resource with production and never enables the smoke routes', () => {
    const st = staging;
    expect(st.vars.ENVIRONMENT).toBe('staging');
    expect(st.vars.SMOKE_ENABLED).toBe('0');
    expect(st.name).toBe('unicou-staging');
    const names: string[] = [
      ...st.d1_databases.map((d: { database_name: string }) => d.database_name),
      ...st.r2_buckets.map((b: { bucket_name: string }) => b.bucket_name),
      ...st.queues.producers.map((q: { queue: string }) => q.queue),
      ...st.queues.consumers.flatMap((q: { queue: string; dead_letter_queue: string }) => [q.queue, q.dead_letter_queue]),
      ...st.analytics_engine_datasets.map((d: { dataset: string }) => d.dataset),
    ];
    for (const n of names) expect(n, n).toMatch(/-staging$|_staging$/);
    expect(st.services).toEqual([{ binding: 'UNICOU_AUTH', service: 'uniauth-staging', entrypoint: 'UniCouClient' }]);
    const prod = new Set((cfg.ratelimits as unknown as { namespace_id: string }[]).map((r) => r.namespace_id));
    for (const r of st.ratelimits) expect(prod.has(r.namespace_id), r.name).toBe(false);
    // Cloudflare's published always-passes Turnstile test key, never a real one.
    expect(st.vars.TURNSTILE_SITE_KEY).toBe('1x00000000000000000000AA');
  });

  it('configures no URL for the Worker: one origin for App, Admin and API, taken from the request', () => {
    expect(cfg.vars).not.toHaveProperty('API_ORIGIN');
    expect(cfg.vars).not.toHaveProperty('APP_URL');
    // SITE_ORIGIN is for native app builds only (app/tool/defines.dart): empty, or exactly an https origin.
    expect(cfg.vars.SITE_ORIGIN).toMatch(/^(|https:\/\/[a-z0-9.-]+)$/);
    expect(cfg.vars.APP_ORIGINS).toBe('');
    expect(cfg.vars.WEB_AUTH_MODE).toBe('cookie');
    for (const r of cfg.routes) expect(r.custom_domain && !r.pattern.includes('/'), r.pattern).toBe(true);
    expect(cfg.assets.run_worker_first).toEqual(['/api/*']);
  });

  it('every binding is UNICOU_* and every resource unicou-* (datasets unicou_*), with no ids', () => {
    const bindings = [
      ...cfg.d1_databases,
      ...cfg.kv_namespaces,
      ...cfg.r2_buckets,
      ...cfg.durable_objects.bindings,
      ...cfg.queues.producers,
      ...cfg.analytics_engine_datasets,
      ...cfg.ratelimits,
      cfg.version_metadata,
      { binding: cfg.assets.binding },
    ].map((b: Binding) => b.binding ?? b.name);
    for (const b of bindings) expect(b).toMatch(/^UNICOU_/);
    const resources = [
      ...cfg.d1_databases.map((d) => d.database_name),
      ...cfg.r2_buckets.map((r) => r.bucket_name),
      ...cfg.queues.producers.map((q) => q.queue),
      ...cfg.queues.consumers.flatMap((q) => [q.queue, q.dead_letter_queue]),
    ];
    // The queue UniAuth owns (and its DLQ), which this Worker only consumes, keeps UniAuth's naming.
    for (const r of resources.filter((n) => !n.startsWith('uniauth-'))) expect(r).toMatch(/^unicou(-[a-z0-9-]+)?$/);
    for (const d of cfg.analytics_engine_datasets) expect(d.dataset).toMatch(/^unicou_/);
    expect(JSON.stringify([cfg.d1_databases, cfg.kv_namespaces])).not.toMatch(/"(database_)?id"/);
  });

  it('no secret is configured as a plain var', () => {
    const secrets = ['SECRET_KEY', 'TURNSTILE_SECRET', 'FCM_SERVICE_ACCOUNT', 'SENTRY_DSN', 'CF_ANALYTICS_TOKEN'];
    for (const s of secrets) expect(cfg.vars).not.toHaveProperty(s);
  });

  it('rate-limit bindings carry the policy values', () => {
    const byName = Object.fromEntries(cfg.ratelimits.map((r) => [r.name, r.simple]));
    expect(byName.UNICOU_API_READ_LIMIT).toEqual({ limit: POLICY.API_READ_LIMIT.limit, period: 60 });
    expect(byName.UNICOU_API_WRITE_LIMIT).toEqual({ limit: POLICY.API_WRITE_LIMIT.limit, period: 60 });
    expect(byName.UNICOU_API_USER_READ_LIMIT).toEqual({ limit: POLICY.API_USER_READ_LIMIT.limit, period: 60 });
    expect(byName.UNICOU_API_USER_WRITE_LIMIT).toEqual({ limit: POLICY.API_USER_WRITE_LIMIT.limit, period: 60 });
    expect(byName.UNICOU_CACHE_BYPASS_LIMIT).toEqual({ limit: POLICY.CACHE_BYPASS_LIMIT.limit, period: 60 });
  });
});

describe('responses (SDD §7 #17, #31)', () => {
  it('JSON responses carry the API CSP and frame protections; 500s never leak internals in production', async () => {
    const res = await app.request('http://localhost:8787/api/v1/health', {}, testEnv());
    expect(res.headers.get('Content-Security-Policy')).toBe("default-src 'none'; frame-ancestors 'none'");
    expect(res.headers.get('X-Frame-Options')).toBe('DENY');
    expect(res.headers.get('Strict-Transport-Security')).toMatch(/max-age=\d+/);
    const prod = await app.request('http://localhost:8787/api/v1/nope', {}, testEnv({ ENVIRONMENT: 'production', APP_ORIGINS: '' }));
    const body = await prod.text();
    expect(body).not.toMatch(/stack|at .*\.ts/);
  });

  it('nothing outside /api/v1 is served', async () => {
    for (const p of ['/', '/index.html', '/api', '/.env', '/wrangler.jsonc'])
      expect((await app.request(`http://localhost:8787${p}`, {}, testEnv())).status, p).toBe(404);
  });
});
