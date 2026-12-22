/**
 * Global Cache-Control default: `private, no-store` on every API response that does not set its own.
 *
 * Mounted outermost in app.ts, so the check runs after every other middleware and route has had its
 * say: the viewer-independent public responses keep theirs (/config and /error-codes via edgeCached,
 * /periods, /status, /schools), /health keeps its `no-store`, viewerEdgeCache statistics keep
 * `private, no-store` + Vary, and private R2 files keep `private, max-age=300`. Everything else —
 * personalized reads, token responses (session, download-url, live tickets), writes — is no-store
 * by default instead of relying on each handler remembering to say so.
 *
 * Errors are covered too: Hono resolves onError/notFound inside next() (see middleware/cors.ts), so
 * this runs on error responses as well. An error whose Cache-Control does not already say no-store
 * is forced to the default: a handler that set a public header with c.header() and then threw would
 * otherwise hand that prepared header to the error response.
 *
 * A WebSocket upgrade (101) carries the socket and is left alone, as in middleware/observe.ts.
 * Only the header is touched; bodies (including streamed files) are never read or rebuilt, except
 * re-wrapping a response whose headers are immutable (a fetched or cached Response).
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';

export const DEFAULT_CACHE_CONTROL = 'private, no-store';

const saysNoStore = (value: string): boolean => value.split(',').some((directive) => directive.trim().toLowerCase() === 'no-store');

export const defaultCacheControl = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  await next();
  if (c.res.status === 101) return;
  const existing = c.res.headers.get('Cache-Control');
  if (existing !== null && (c.res.status < 400 || saysNoStore(existing))) return;
  try {
    c.res.headers.set('Cache-Control', DEFAULT_CACHE_CONTROL);
  } catch {
    // Immutable headers (a fetched or cached Response): rebuild the response, body stream untouched.
    c.res = new Response(c.res.body, c.res);
    c.res.headers.set('Cache-Control', DEFAULT_CACHE_CONTROL);
  }
};
