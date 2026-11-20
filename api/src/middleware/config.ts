/**
 * Fail-closed startup checks (SDD §4.3): an invalid APP_ORIGINS / API_ORIGIN / WEB_AUTH_MODE,
 * or SMOKE_ENABLED=1 in production, makes every request 503 instead of serving with a weakened policy.
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { ConfigError, getOriginConfig } from '../lib/origins';

export const configGuard = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const cfg = getOriginConfig(c.env);
  if (cfg instanceof ConfigError) {
    console.error(JSON.stringify({ level: 'fatal', msg: 'invalid configuration', reason: cfg.message, request_id: c.get('requestId') }));
    throw new AppError('common.errUnavailable', { cause: cfg });
  }
  await next();
};
