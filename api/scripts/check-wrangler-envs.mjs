#!/usr/bin/env node
/**
 * Validates wrangler.jsonc against SDD §4.2–§4.4 and §18. Exit 1 on any violation.
 *   node scripts/check-wrangler-envs.mjs            # structural checks (CI)
 *   node scripts/check-wrangler-envs.mjs --strict   # also fail on placeholders (before a real deploy)
 * Layout: top level = production, env.staging = staging; one Worker serves App, Admin and API on one origin.
 * Env ALLOW_ORIGIN_TRANSITION=1 permits a non-empty APP_ORIGINS (W→D transition, A-22).
 */
import { readFileSync } from 'node:fs';

const strict = process.argv.includes('--strict');
const allowTransition = process.env.ALLOW_ORIGIN_TRANSITION === '1';
const file = new URL('../wrangler.jsonc', import.meta.url);

/** Strip // and /* *\/ comments outside strings, and trailing commas. */
export function parseJsonc(text) {
  let out = '';
  let inStr = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    const next = text[i + 1];
    if (inStr) {
      out += ch;
      if (ch === '\\') out += text[++i] ?? '';
      else if (ch === '"') inStr = false;
    } else if (ch === '"') {
      inStr = true;
      out += ch;
    } else if (ch === '/' && next === '/') {
      while (i < text.length && text[i] !== '\n') i++;
      out += '\n';
    } else if (ch === '/' && next === '*') {
      i += 2;
      while (i < text.length && !(text[i] === '*' && text[i + 1] === '/')) i++;
      i++;
    } else out += ch;
  }
  return JSON.parse(out.replace(/,(\s*[}\]])/g, '$1'));
}

const cfg = parseJsonc(readFileSync(file, 'utf8'));
const errors = [];
const fail = (where, msg) => errors.push(`${where}: ${msg}`);

const REQUIRED_VARS = [
  'ENVIRONMENT',
  'APP_ORIGINS',
  'WEB_AUTH_MODE',
  'SMOKE_ENABLED',
  'TURNSTILE_SITE_KEY',
  'FCM_PROJECT_ID',
  'EMAIL_PROVIDER',
  'EMAIL_FROM',
  'EMAIL_SANDBOX',
];
const REQUIRED = {
  d1_databases: ['UNICOU_DB'],
  kv_namespaces: ['UNICOU_KV'],
  r2_buckets: ['UNICOU_R2_FILES', 'UNICOU_R2_EXPORTS'],
  durable_objects: ['UNICOU_COURSE_LIVE', 'UNICOU_RATE_LIMITER', 'UNICOU_JOB_LOCK'],
  queues: ['UNICOU_EMAIL_QUEUE', 'UNICOU_PUSH_QUEUE', 'UNICOU_EXPORT_QUEUE'],
  ratelimits: [
    'UNICOU_API_READ_LIMIT',
    'UNICOU_API_WRITE_LIMIT',
    'UNICOU_CACHE_BYPASS_LIMIT',
    'UNICOU_LIMIT_10_PER_MIN',
    'UNICOU_LIMIT_30_PER_MIN',
    'UNICOU_LIMIT_60_PER_MIN',
    'UNICOU_LIMIT_120_PER_MIN',
  ],
  analytics_engine_datasets: ['UNICOU_API_METRICS', 'UNICOU_LIVE_METRICS'],
};
const SCOPES = {
  production: { environment: 'production', name: 'unicou' },
  staging: { environment: 'staging', name: 'unicou-staging' },
};
/** No configured URLs: the Worker takes its origin from the request (one origin for App, Admin and API). */
const FORBIDDEN_VARS = ['API_ORIGIN', 'APP_URL'];

function bindingNames(section, key) {
  switch (key) {
    case 'durable_objects':
      return (section?.bindings ?? []).map((b) => b.name);
    case 'queues':
      return (section?.producers ?? []).map((b) => b.binding);
    case 'ratelimits':
      return (section ?? []).map((b) => b.name);
    default:
      return (section ?? []).map((b) => b.binding);
  }
}

function checkOrigin(where, value) {
  if (value.includes('*')) return fail(where, `wildcard origin "${value}"`);
  let u;
  try {
    u = new URL(value);
  } catch {
    return fail(where, `not a URL "${value}"`);
  }
  if (u.protocol !== 'https:') fail(where, `origin must be https "${value}"`);
  if (value.endsWith('/') || u.pathname !== '/' || u.search || u.hash) fail(where, `origin must be scheme://host[:port] "${value}"`);
}

/** Every binding is UNICOU_*; every resource is unicou-* (Analytics Engine datasets: unicou_*); no resource ids. */
function checkNaming(where, scope) {
  const bindings = [
    ...Object.entries(REQUIRED).flatMap(([key]) => bindingNames(scope[key], key)),
    scope.assets?.binding,
    scope.version_metadata?.binding,
  ].filter((b) => b !== undefined);
  for (const b of bindings) if (!String(b).startsWith('UNICOU_')) fail(where, `binding "${b}" must start with UNICOU_`);
  const resources = [
    ...(scope.d1_databases ?? []).map((d) => d.database_name),
    ...(scope.r2_buckets ?? []).map((r) => r.bucket_name),
    ...(scope.queues?.producers ?? []).map((q) => q.queue),
    ...(scope.queues?.consumers ?? []).flatMap((q) => [q.queue, q.dead_letter_queue]),
  ].filter((r) => r !== undefined);
  for (const r of resources) if (!/^unicou(-[a-z0-9-]+)?$/.test(String(r))) fail(where, `resource "${r}" must be unicou-*`);
  for (const d of scope.analytics_engine_datasets ?? [])
    if (!/^unicou_[a-z0-9_]+$/.test(d.dataset)) fail(where, `dataset "${d.dataset}" must be unicou_*`);
  for (const d of scope.d1_databases ?? []) if (d.database_id) fail(where, 'D1 ids are provisioned on deploy: remove database_id');
  for (const k of scope.kv_namespaces ?? []) if (k.id) fail(where, 'KV ids are provisioned on deploy: remove id');
}

/** One Worker serves the site: App + Admin as Static Assets, only /api/* runs the Worker (SDD §4.2). */
function checkAssets(where, assets) {
  if (!assets) return fail(where, 'missing assets (the App and Admin are served by this Worker)');
  if (assets.directory !== '../build/site') fail(where, 'assets.directory must be "../build/site" (scripts/build-site.sh)');
  if (assets.not_found_handling !== 'single-page-application') fail(where, 'assets.not_found_handling must be single-page-application');
  const first = assets.run_worker_first;
  if (!Array.isArray(first) || !first.includes('/api/*')) fail(where, 'assets.run_worker_first must include "/api/*"');
}

function checkScope(where, scope, spec) {
  if (scope.name !== spec.name) fail(where, `name must be "${spec.name}", got "${scope.name}"`);
  const vars = scope.vars ?? {};
  for (const v of REQUIRED_VARS) if (!(v in vars)) fail(where, `missing var ${v}`);
  for (const v of FORBIDDEN_VARS) if (v in vars) fail(where, `${v} must not be configured: the origin comes from the request`);
  for (const [key, names] of Object.entries(REQUIRED)) {
    const have = new Set(bindingNames(scope[key], key));
    for (const n of names) if (!have.has(n)) fail(where, `missing ${key} binding ${n}`);
  }
  if (scope.version_metadata?.binding !== 'UNICOU_VERSION_METADATA')
    fail(where, 'missing version_metadata binding UNICOU_VERSION_METADATA');
  checkNaming(where, scope);
  checkAssets(where, scope.assets);
  for (const consumer of scope.queues?.consumers ?? []) {
    if (consumer.max_retries !== 5 || consumer.max_batch_size !== 25 || !consumer.dead_letter_queue)
      fail(where, `queue consumer ${consumer.queue} must use max_batch_size 25, max_retries 5 and a DLQ (SDD §14.3)`);
  }
  const nsIds = (scope.ratelimits ?? []).map((r) => Number(r.namespace_id));
  if (new Set(nsIds).size !== nsIds.length) fail(where, 'duplicate ratelimit namespace_id');
  for (const id of nsIds) if (id >= 1001 && id <= 1009) fail(where, `ratelimit namespace_id ${id} collides with UniBooks (1001–1009)`);
  const appOrigins = String(vars.APP_ORIGINS ?? '')
    .split(',')
    .map((x) => x.trim())
    .filter(Boolean);
  for (const o of appOrigins) checkOrigin(`${where}.APP_ORIGINS`, o);
  if (appOrigins.length > 0 && !allowTransition)
    fail(where, 'APP_ORIGINS must be empty: App, Admin and API share one origin (ALLOW_ORIGIN_TRANSITION=1 during A-22)');
  if (vars.WEB_AUTH_MODE !== 'cookie') fail(where, 'WEB_AUTH_MODE must be cookie (same origin)');
  if (!['0', '1'].includes(vars.SMOKE_ENABLED)) fail(where, 'SMOKE_ENABLED must be "0" or "1"');
  if (vars.ENVIRONMENT !== spec.environment) fail(where, `ENVIRONMENT must be ${spec.environment}`);
  if (spec.environment === 'production' && vars.SMOKE_ENABLED !== '0') fail(where, 'SMOKE_ENABLED must be "0" in production');
  if (scope.workers_dev !== true) fail(where, 'workers_dev must be true (the pre-launch W phase URL)');
  // Custom Domains are optional (none until a domain is bought); any route must take the whole hostname.
  for (const r of scope.routes ?? []) {
    const pattern = typeof r === 'string' ? r : r.pattern;
    if (typeof r !== 'object' || r.custom_domain !== true || String(pattern).includes('/'))
      fail(where, `serve the whole hostname: use { "pattern": "<domain>", "custom_domain": true }, got "${pattern}"`);
  }
  if (!scope.observability?.enabled) fail(where, 'observability.enabled must be true');
}

if (cfg.main !== 'src/index.ts') fail('top', 'main must be src/index.ts');
checkScope('production (top level)', cfg, SCOPES.production);
const doClasses = new Set((cfg.migrations ?? []).flatMap((m) => [...(m.new_sqlite_classes ?? []), ...(m.new_classes ?? [])]));
for (const c of ['CourseLive', 'RateLimiter', 'JobLock']) if (!doClasses.has(c)) fail('top.migrations', `missing DO class ${c}`);
const extra = Object.keys(cfg.env ?? {}).filter((e) => e !== 'staging');
if (extra.length) fail('env', `only env.staging is expected (top level is production), got ${extra.join(', ')}`);
if (!cfg.env?.staging) fail('env.staging', 'missing');
else checkScope('env.staging', { ...cfg.env.staging, main: cfg.main }, SCOPES.staging);

if (strict) {
  const text = JSON.stringify(cfg);
  for (const marker of ['TODO_']) {
    if (text.includes(marker)) fail('strict', `placeholder "${marker}" still present`);
  }
}

if (errors.length) {
  console.error(`wrangler.jsonc check failed (${errors.length}):\n  - ${errors.join('\n  - ')}`);
  process.exit(1);
}
console.log(`wrangler.jsonc OK (production + staging${strict ? ', strict' : ''})`);
