#!/usr/bin/env node
/**
 * Validates wrangler.jsonc against SDD §4.2–§4.4 and §18.1. Exit 1 on any violation.
 *   node scripts/check-wrangler-envs.mjs            # structural checks (CI)
 *   node scripts/check-wrangler-envs.mjs --strict   # also fail on placeholders (before a real deploy)
 * Env ALLOW_ORIGIN_TRANSITION=1 permits non-empty APP_ORIGINS on D-phase envs (W→D transition, A-22).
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
  'API_ORIGIN',
  'APP_URL',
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
  d1_databases: ['DB'],
  kv_namespaces: ['KV'],
  r2_buckets: ['R2_FILES', 'R2_EXPORTS'],
  durable_objects: ['COURSE_LIVE', 'RATE_LIMITER', 'JOB_LOCK'],
  queues: ['EMAIL_QUEUE', 'PUSH_QUEUE', 'EXPORT_QUEUE'],
  ratelimits: [
    'API_READ_LIMIT',
    'API_WRITE_LIMIT',
    'CACHE_BYPASS_LIMIT',
    'LIMIT_10_PER_MIN',
    'LIMIT_30_PER_MIN',
    'LIMIT_60_PER_MIN',
    'LIMIT_120_PER_MIN',
  ],
  analytics_engine_datasets: ['API_METRICS', 'LIVE_METRICS'],
};
const ENVS = {
  staging: { phase: 'W', environment: 'staging', name: 'unicou-api-staging' },
  'staging-domain': { phase: 'D', environment: 'staging', name: 'unicou-api-staging' },
  production: { phase: 'W', environment: 'production', name: 'unicou-api' },
  'production-domain': { phase: 'D', environment: 'production', name: 'unicou-api' },
};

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

function checkOrigin(where, value, { allowLocalHttp }) {
  if (value.includes('*')) return fail(where, `wildcard origin "${value}"`);
  let u;
  try {
    u = new URL(value);
  } catch {
    return fail(where, `not a URL "${value}"`);
  }
  const local = ['localhost', '127.0.0.1', '[::1]'].includes(u.hostname);
  if (u.protocol !== 'https:' && !(allowLocalHttp && local && u.protocol === 'http:')) fail(where, `origin must be https "${value}"`);
  if (value.endsWith('/') || u.pathname !== '/' || u.search || u.hash) fail(where, `origin must be scheme://host[:port] "${value}"`);
}

function checkScope(where, scope, { allowLocalHttp }) {
  const vars = scope.vars ?? {};
  for (const v of REQUIRED_VARS) if (!(v in vars)) fail(where, `missing var ${v}`);
  for (const [key, names] of Object.entries(REQUIRED)) {
    const have = new Set(bindingNames(scope[key], key));
    for (const n of names) if (!have.has(n)) fail(where, `missing ${key} binding ${n}`);
  }
  if (scope.version_metadata?.binding !== 'CF_VERSION_METADATA') fail(where, 'missing version_metadata binding CF_VERSION_METADATA');
  for (const consumer of scope.queues?.consumers ?? []) {
    if (consumer.max_retries !== 5 || consumer.max_batch_size !== 25 || !consumer.dead_letter_queue)
      fail(where, `queue consumer ${consumer.queue} must use max_batch_size 25, max_retries 5 and a DLQ (SDD §14.3)`);
  }
  const nsIds = (scope.ratelimits ?? []).map((r) => Number(r.namespace_id));
  if (new Set(nsIds).size !== nsIds.length) fail(where, 'duplicate ratelimit namespace_id');
  for (const id of nsIds) if (id >= 1001 && id <= 1009) fail(where, `ratelimit namespace_id ${id} collides with UniBooks (1001–1009)`);
  if (typeof vars.API_ORIGIN === 'string') checkOrigin(`${where}.API_ORIGIN`, vars.API_ORIGIN, { allowLocalHttp });
  const appOrigins = String(vars.APP_ORIGINS ?? '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
  for (const o of appOrigins) {
    checkOrigin(`${where}.APP_ORIGINS`, o, { allowLocalHttp });
    if (o === vars.API_ORIGIN) fail(where, 'APP_ORIGINS must not contain API_ORIGIN');
  }
  if (!['cookie', 'bearer'].includes(vars.WEB_AUTH_MODE)) fail(where, `WEB_AUTH_MODE must be cookie|bearer`);
  if (!['0', '1'].includes(vars.SMOKE_ENABLED)) fail(where, 'SMOKE_ENABLED must be "0" or "1"');
  return { vars, appOrigins };
}

/** One Worker serves the site: App + Admin as Static Assets, only /api/* runs the Worker (SDD §4.2). */
function checkAssets(where, assets) {
  if (!assets) return fail(where, 'missing assets (the App and Admin are served by this Worker)');
  if (assets.directory !== '../build/site') fail(where, 'assets.directory must be "../build/site" (scripts/build-site.sh)');
  if (assets.binding !== 'ASSETS') fail(where, 'assets.binding must be ASSETS');
  if (assets.not_found_handling !== 'single-page-application') fail(where, 'assets.not_found_handling must be single-page-application');
  const first = assets.run_worker_first;
  if (!Array.isArray(first) || !first.includes('/api/*')) fail(where, 'assets.run_worker_first must include "/api/*"');
}

// Top-level (local dev) scope
if (cfg.main !== 'src/index.ts') fail('top', 'main must be src/index.ts');
checkAssets('top', cfg.assets);
checkScope('top', cfg, { allowLocalHttp: true });
const doClasses = new Set((cfg.migrations ?? []).flatMap((m) => [...(m.new_sqlite_classes ?? []), ...(m.new_classes ?? [])]));
for (const c of ['CourseLive', 'RateLimiter', 'JobLock']) if (!doClasses.has(c)) fail('top.migrations', `missing DO class ${c}`);

for (const [envName, spec] of Object.entries(ENVS)) {
  const where = `env.${envName}`;
  const scope = cfg.env?.[envName];
  if (!scope) {
    fail(where, 'missing');
    continue;
  }
  if (scope.name !== spec.name) fail(where, `name must be "${spec.name}" (same Worker script across W/D phases), got "${scope.name}"`);
  checkAssets(where, scope.assets);
  const { vars, appOrigins } = checkScope(where, scope, { allowLocalHttp: false });
  if (vars.ENVIRONMENT !== spec.environment) fail(where, `ENVIRONMENT must be ${spec.environment}`);
  if (spec.environment === 'production' && vars.SMOKE_ENABLED !== '0') fail(where, 'SMOKE_ENABLED must be "0" in production');
  if (spec.phase === 'W') {
    if (scope.workers_dev !== true) fail(where, 'W phase requires workers_dev: true');
    if (scope.routes?.length) fail(where, 'W phase must not declare routes');
    if (appOrigins.length > 0) fail(where, 'APP_ORIGINS must be empty: the App is served from this Worker (same origin)');
  } else {
    const routes = scope.routes ?? [];
    if (routes.length === 0) fail(where, 'D phase requires routes');
    for (const r of routes) {
      const pattern = typeof r === 'string' ? r : r.pattern;
      if (typeof r !== 'object' || r.custom_domain !== true || String(pattern).includes('/'))
        fail(where, `D phase serves the whole hostname: use { "pattern": "<domain>", "custom_domain": true }, got "${pattern}"`);
    }
    if (vars.WEB_AUTH_MODE !== 'cookie') fail(where, 'D phase must use WEB_AUTH_MODE=cookie');
    if (appOrigins.length > 0 && !allowTransition)
      fail(where, 'D phase APP_ORIGINS must be empty (set ALLOW_ORIGIN_TRANSITION=1 during A-22 transition)');
  }
  if (!scope.observability?.enabled) fail(where, 'observability.enabled must be true');
}

if (strict) {
  const text = JSON.stringify(cfg.env ?? {});
  for (const marker of [
    '.acct.workers.dev',
    'unicou.example',
    '00000000000000000000000000000000',
    '00000000-0000-0000-0000-000000000000',
    'TODO_',
  ]) {
    if (text.includes(marker)) fail('strict', `placeholder "${marker}" still present (A-08 / resource IDs)`);
  }
}

if (errors.length) {
  console.error(`wrangler.jsonc check failed (${errors.length}):\n  - ${errors.join('\n  - ')}`);
  process.exit(1);
}
console.log(`wrangler.jsonc OK (${Object.keys(ENVS).length} envs${strict ? ', strict' : ''})`);
