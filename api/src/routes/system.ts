/**
 * System routes (SDD §9.2 系統): /health, /config, /error-codes.
 * /config and /error-codes are viewer-independent and edge-cached (SDD §12.2); the cache key embeds the
 * deployment version, so a deploy never serves a previous version's config. (Cache API is a no-op on
 * *.workers.dev hosts, so in the W phase these are simply computed per request.)
 */
import { Hono } from 'hono';
import type { AppEnv, Env } from '../env';
import { edgeCached } from '../lib/edgeCache';
import { ERROR_CODES } from '../lib/errors';
import { PUBLIC_POLICY } from '../lib/policy';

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

export const systemRoutes = new Hono<AppEnv>()
  .get('/health', async (c) => {
    const [d1, kv] = await Promise.all([check(() => c.env.DB.prepare('SELECT 1').first()), check(() => c.env.KV.get('health:probe'))]);
    const ok = d1 === 'ok' && kv === 'ok';
    c.header('Cache-Control', 'no-store');
    return c.json({ status: ok ? 'ok' : 'degraded', checks: { d1, kv }, version: c.env.CF_VERSION_METADATA.id }, ok ? 200 : 503);
  })
  .get('/config', (c) => edgeCached(c, `config/${deployKey(c.env)}`, () => Response.json(configDocument(c.env))))
  .get('/error-codes', (c) => edgeCached(c, `error-codes/${deployKey(c.env)}`, () => Response.json(errorCodesDocument())));
