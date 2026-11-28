/**
 * sameOriginGuard — CSRF defence for unsafe methods and WebSocket upgrades (SDD §6.2 #4, §6.8.1).
 *
 *  0. The request itself must be https (http://localhost only in development / test).
 *  1. Origin present → must be an allowed origin (the request's own origin ∪ APP_ORIGINS), exact match.
 *  2. Sec-Fetch-Site:
 *       same-origin | none → pass
 *       same-site          → pass only if Origin ∈ APP_ORIGINS (other *.workers.dev Workers are same-site too)
 *       cross-site         → pass only in WEB_AUTH_MODE=bearer, Origin ∈ APP_ORIGINS, and the request uses Bearer;
 *                            or, for public play (/api/v1/public/*, never cookie-authenticated), Origin ∈ APP_ORIGINS
 *  3. Neither header → pass (non-browser client; it cannot carry a victim's cookies).
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { ConfigError, getOriginConfig, isAllowedOrigin, selfOrigin, type OriginConfig } from '../lib/origins';

const SAFE_METHODS = new Set(['GET', 'HEAD', 'OPTIONS']);

export function isWebSocketUpgrade(req: Request): boolean {
  return req.headers.get('upgrade')?.toLowerCase() === 'websocket';
}

export function hasBearer(req: Request): boolean {
  return /^Bearer\s+\S/i.test(req.headers.get('authorization') ?? '');
}

/** Public play (join by code, guest answers): no cookies or sessions involved, so no CSRF to defend. */
export function isPublicPlay(req: Request): boolean {
  return new URL(req.url).pathname.startsWith('/api/v1/public/');
}

export type OriginVerdict = 'pass' | 'forbidden';

/** Pure decision function, exported for table-driven tests. */
export function judgeOrigin(req: Request, cfg: OriginConfig): OriginVerdict {
  if (SAFE_METHODS.has(req.method) && !isWebSocketUpgrade(req)) return 'pass';

  const origin = req.headers.get('origin');
  const site = req.headers.get('sec-fetch-site');

  if (selfOrigin(req, cfg) === null) return 'forbidden';
  if (origin !== null && !isAllowedOrigin(origin, req, cfg)) return 'forbidden';

  if (site !== null) {
    switch (site) {
      case 'same-origin':
      case 'none':
        return 'pass';
      case 'same-site':
        return origin !== null && cfg.appOrigins.has(origin) ? 'pass' : 'forbidden';
      case 'cross-site':
        if (origin !== null && cfg.appOrigins.has(origin) && isPublicPlay(req)) return 'pass';
        return cfg.webAuthMode === 'bearer' && origin !== null && cfg.appOrigins.has(origin) && hasBearer(req) ? 'pass' : 'forbidden';
      default:
        return 'forbidden';
    }
  }
  return 'pass';
}

export const sameOriginGuard = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const cfg = getOriginConfig(c.env);
  if (cfg instanceof ConfigError) throw new AppError('common.errUnavailable', { cause: cfg });
  if (judgeOrigin(c.req.raw, cfg) === 'forbidden') throw new AppError('common.errForbiddenOrigin');
  await next();
};
