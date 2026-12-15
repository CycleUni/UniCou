/**
 * CORS allowlist (SDD §6.8.2). Only for cross-origin App origins in APP_ORIGINS.
 *  - APP_ORIGINS empty (D phase, same-origin) → no Access-Control-* at all; every OPTIONS → 404.
 *  - Request Origin compared exactly against the normalised allowlist (no suffix / wildcard matching).
 *  - Match → Allow-Origin = that origin (never `*`), Vary: Origin, Allow-Credentials in cookie mode.
 *  - Runs before apiThrottle/sameOriginGuard; error responses produced downstream still get CORS headers,
 *    because Hono resolves onError inside next() and this middleware decorates c.res afterwards.
 * CORS only governs whether the browser may READ a response; CSRF is sameOriginGuard's job.
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { ConfigError, getOriginConfig } from '../lib/origins';
import { POLICY } from '../lib/policy';

export const CORS_ALLOW_METHODS = 'GET, POST, PUT, PATCH, DELETE';
/**
 * `Authorization` is allowed in both modes: cookie-mode web still sends `Authorization: Upload <token>` on
 * the upload PUT (SDD §13.1). Allowing the header grants nothing by itself — the token is the credential.
 */
export const CORS_ALLOW_HEADERS = [
  'Content-Type',
  'Idempotency-Key',
  'Authorization',
  'X-Guest-Token',
  // `X-UniCou-App` (SDD §22.32.5): the App's platform and version on every request.
  'X-UniCou-App',
  // The newer question types the App can show (SDD §22.53.4).
  'X-UniCou-Item-Types',
  // Safe Exam Browser adds its two hashes to every request; the web app sends the other three from SEB's JavaScript API.
  'X-SafeExamBrowser-RequestHash',
  'X-SafeExamBrowser-ConfigKeyHash',
  'X-UniCou-Seb-Page',
  'X-UniCou-Seb-Config-Key',
  'X-UniCou-Seb-Browser-Key',
  // Windows Take a Test (docs/05-seb-api.md §8): the page's report that the device is locked down.
  'X-UniCou-Tat',
] as const;
export const CORS_EXPOSE_HEADERS =
  'Retry-After, X-Cache-Version, Idempotent-Replayed, X-UniCou-Exported, X-UniCou-Skipped, X-UniCou-Seb-Nonce';

function appendVary(headers: Headers, value: string): void {
  const current = headers.get('Vary');
  if (current === null || current === '') headers.set('Vary', value);
  else if (!current.split(',').some((v) => v.trim().toLowerCase() === value.toLowerCase())) headers.set('Vary', `${current}, ${value}`);
}

export const cors = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const cfg = getOriginConfig(c.env);
  if (cfg instanceof ConfigError) throw new AppError('common.errUnavailable', { cause: cfg });

  const enabled = cfg.appOrigins.size > 0;
  const origin = c.req.header('Origin');
  const matched = enabled && origin !== undefined && cfg.appOrigins.has(origin);
  const credentials = cfg.webAuthMode === 'cookie';

  if (c.req.method === 'OPTIONS') {
    if (!matched) throw new AppError('common.errNotFound');
    const headers = new Headers({
      'Access-Control-Allow-Origin': origin,
      'Access-Control-Allow-Methods': CORS_ALLOW_METHODS,
      'Access-Control-Allow-Headers': CORS_ALLOW_HEADERS.join(', '),
      'Access-Control-Max-Age': String(POLICY.CORS_MAX_AGE_SECONDS),
      Vary: 'Origin',
    });
    if (credentials) headers.set('Access-Control-Allow-Credentials', 'true');
    return new Response(null, { status: 204, headers });
  }

  await next();

  if (!enabled) return undefined;
  appendVary(c.res.headers, 'Origin');
  if (!matched) return undefined;
  c.res.headers.set('Access-Control-Allow-Origin', origin);
  c.res.headers.set('Access-Control-Expose-Headers', CORS_EXPOSE_HEADERS);
  if (credentials) c.res.headers.set('Access-Control-Allow-Credentials', 'true');
  return undefined;
};
