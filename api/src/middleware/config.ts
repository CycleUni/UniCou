/**
 * Fail-closed startup checks (SDD §4.3): an invalid APP_ORIGINS / WEB_AUTH_MODE,
 * or SMOKE_ENABLED=1 in production, makes every request 503 instead of serving with a weakened policy.
 * Softer problems in production (SECRET_KEY, TURNSTILE_SITE_KEY) are only logged once (lib/envCheck.ts), never refused.
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { logConfigWarningsOnce } from '../lib/envCheck';
import { AppError } from '../lib/errors';
import { ConfigError, getOriginConfig } from '../lib/origins';

export const configGuard = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const cfg = getOriginConfig(c.env);
  if (cfg instanceof ConfigError) {
    console.error(JSON.stringify({ level: 'fatal', msg: 'invalid configuration', reason: cfg.message }));
    throw new AppError('common.errUnavailable', { cause: cfg });
  }
  logConfigWarningsOnce(c.env);
  await next();
};
