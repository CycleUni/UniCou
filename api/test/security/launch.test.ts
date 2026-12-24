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
  workers_dev: boolean;
  preview_urls: boolean;
  routes: { pattern: string; custom_domain?: boolean }[];
  ratelimits: { name: string; simple: { limit: number; period: number } }[];
  hyperdrive: Binding[];
  kv_namespaces: Binding[];
  r2_buckets: (Binding & { bucket_name: string })[];
  durable_objects: { bindings: Binding[] };
  queues: {
    producers: (Binding & { queue: string })[];
    consumers: { queue: string; dead_letter_queue?: string; max_batch_size: number }[];
  };
  analytics_engine_datasets: (Binding & { dataset: string })[];
  assets: { binding: string; run_worker_first: string[] };
  version_metadata: Binding;
  observability: { logs: { invocation_logs: boolean } };
};
const cfg = parseJsonc(wranglerRaw) as Config;

it('Workers Logs keep no invocation logs: they store full URLs, such as a calendar feed’s secret path (SDD §22.76)', () => {
  expect(cfg.observability.logs.invocation_logs).toBe(false);
});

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
  it('is one configuration, the production one (local dev overrides it with .dev.vars)', () => {
    expect(cfg.env).toBeUndefined();
    expect(cfg.vars.ENVIRONMENT).toBe('production');
    expect(cfg.vars.SMOKE_ENABLED).toBe('0');
  });

  it('configures no URL for the Worker: one origin for App, Admin and API, taken from the request', () => {
    expect(cfg.vars).not.toHaveProperty('API_ORIGIN');
    expect(cfg.vars).not.toHaveProperty('APP_URL');
    // SITE_ORIGIN is for native app builds only (app/tool/defines.dart): empty, or exactly an https origin.
    expect(cfg.vars.SITE_ORIGIN).toMatch(/^(|https:\/\/[a-z0-9.-]+)$/);
    expect(cfg.vars.APP_ORIGINS).toBe('');
    expect(cfg.vars.WEB_AUTH_MODE).toBe('cookie');
    for (const r of cfg.routes) expect(r.custom_domain && !r.pattern.includes('/'), r.pattern).toBe(true);
    // The API, the way back from CycleUni (test/lib/signInCallback.test.ts), and the MCP server's paths (test/mcp/site.test.ts). Never '/' or a page of the App: each load would count as a request.
    expect(cfg.assets.run_worker_first).toEqual([
      '/api/*',
      '/auth/callback',
      '/mcp',
      '/mcp/*',
      '/.well-known/oauth-protected-resource/mcp',
      '/.well-known/oauth-authorization-server',
    ]);
  });

  it('every binding is UNICOU_* and every resource unicou-* (datasets unicou_*), (KV and Hyperdrive are pinned by id: auto-provisioning would name the KV unicou-unicou-kv)', () => {
    const bindings = [
      ...cfg.hyperdrive,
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
      ...cfg.r2_buckets.map((r) => r.bucket_name),
      ...cfg.queues.producers.map((q) => q.queue),
      ...cfg.queues.consumers.flatMap((q) => (q.dead_letter_queue === undefined ? [q.queue] : [q.queue, q.dead_letter_queue])),
    ];
    // The queue UniAuth owns (and its DLQ), which this Worker only consumes, keeps UniAuth's naming.
    for (const r of resources.filter((n) => !n.startsWith('uniauth-'))) expect(r).toMatch(/^unicou(-[a-z0-9-]+)?$/);
    for (const d of cfg.analytics_engine_datasets) expect(d.dataset).toMatch(/^unicou_/);
    expect(JSON.stringify(cfg.kv_namespaces)).toMatch(/"id": ?"[0-9a-f]{32}"/);
  });

  it('push runs one message per invocation and its dead letters are consumed', () => {
    const byQueue = Object.fromEntries(cfg.queues.consumers.map((q) => [q.queue, q]));
    expect(byQueue['unicou-push']?.max_batch_size).toBe(1);
    expect(byQueue['unicou-push']?.dead_letter_queue).toBe('unicou-push-dlq');
    expect(byQueue['unicou-push-dlq']).toBeDefined();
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
    // Signed-out limits live on bindings so they write no Durable Object rows.
    expect(byName.UNICOU_LIMIT_6000_PER_MIN).toEqual({ limit: POLICY.LOGIN_IP_LIMIT.limit, period: 60 });
    expect(POLICY.AUTH_IP_LIMIT).toEqual(POLICY.LOGIN_IP_LIMIT);
    expect(byName.UNICOU_LIMIT_10_PER_MIN).toEqual({ limit: POLICY.LOGIN_ACCOUNT_LIMIT.limit, period: 60 });
    expect(byName.UNICOU_LIMIT_300_PER_MIN).toEqual({ limit: POLICY.PUBLIC_JOIN_LIMIT.limit, period: 60 });
    expect(byName.UNICOU_LIMIT_120_PER_MIN).toEqual({ limit: POLICY.CALENDAR_ICS_MISS_LIMIT.limit, period: 60 });
    for (const w of [POLICY.LOGIN_IP_LIMIT, POLICY.LOGIN_ACCOUNT_LIMIT, POLICY.PUBLIC_JOIN_LIMIT, POLICY.CALENDAR_ICS_MISS_LIMIT])
      expect(w.windowMs).toBe(60_000);
  });

  it('only unicou.app serves the Worker: no workers.dev host, no preview URLs (they skip the zone WAF)', () => {
    expect(cfg.workers_dev).toBe(false);
    expect(cfg.preview_urls).toBe(false);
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
