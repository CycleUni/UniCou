/**
 * System routes (SDD §9.2 系統): /health, /config, /error-codes, /periods.
 * /config and /error-codes are viewer-independent and edge-cached (SDD §12.2); the cache key embeds the
 * deployment version, so a deploy never serves a previous version's config. (Cache API is a no-op on
 * *.workers.dev hosts, so in the W phase these are simply computed per request.)
 */
import { Hono } from 'hono';
import type { AppEnv, Env } from '../env';
import { edgeCached } from '../lib/edgeCache';
import { ERROR_CODES } from '../lib/errors';
import { PUBLIC_POLICY } from '../lib/policy';
import { readDefaultPeriods, schoolLevel, schoolPeriodsRev } from '../services/periods/periods';
import { listPublicSchools } from '../services/schools/schools';

export const API_VERSION = 'v1';

async function check(fn: () => Promise<unknown>): Promise<'ok' | 'fail'> {
  try {
    await fn();
    return 'ok';
  } catch {
    return 'fail';
  }
}

export function errorCodesDocument() {
  return {
    version: 1,
    codes: Object.entries(ERROR_CODES)
      .map(([code, status]) => ({ code, status }))
      .sort((a, b) => a.code.localeCompare(b.code)),
  };
}

export function configDocument(env: Env) {
  return {
    api_version: API_VERSION,
    environment: env.ENVIRONMENT,
    turnstile_site_key: env.TURNSTILE_SITE_KEY,
    min_app_version: env.MIN_APP_VERSION,
    web_auth_mode: env.WEB_AUTH_MODE,
    policy: PUBLIC_POLICY,
  };
}

const deployKey = (env: Env) => `${env.ENVIRONMENT}/${env.CF_VERSION_METADATA.id}`;

/** Shorter than PUBLIC_CACHE_CONTROL: an admin change should reach clients within a minute. */
const PERIODS_CACHE_CONTROL = 'public, max-age=60, stale-while-revalidate=300';

export const systemRoutes = new Hono<AppEnv>()
  .get('/health', async (c) => {
    const [d1, kv] = await Promise.all([check(() => c.env.DB.prepare('SELECT 1').first()), check(() => c.env.KV.get('health:probe'))]);
    const ok = d1 === 'ok' && kv === 'ok';
    c.header('Cache-Control', 'no-store');
    return c.json({ status: ok ? 'ok' : 'degraded', checks: { d1, kv }, version: c.env.CF_VERSION_METADATA.id }, ok ? 200 : 503);
  })
  .get('/config', (c) => edgeCached(c, `config/${deployKey(c.env)}`, () => Response.json(configDocument(c.env))))
  .get('/error-codes', (c) => edgeCached(c, `error-codes/${deployKey(c.env)}`, () => Response.json(errorCodesDocument())))
  // Schools for the picker (docs/04-admin.md §4.3). Public: shown before sign-in too. Short TTL, no per-user data.
  .get('/schools', async (c) => {
    c.header('Cache-Control', 'public, max-age=60');
    return c.json({ results: await listPublicSchools(c.env) });
  })
  // Platform default period table, or the built-in one (SDD §22.10); a school's own table comes with the user / course JSON. Public: the App needs it before sign-in.
  // Not part of /config, which is cached per deployment; this key embeds the school table's KV version.
  .get('/periods', async (c) =>
    edgeCached(
      c,
      `periods/${deployKey(c.env)}/${await schoolPeriodsRev(c.env)}`,
      async () => Response.json(schoolLevel(await readDefaultPeriods(c.env))),
      PERIODS_CACHE_CONTROL,
    ),
  );
