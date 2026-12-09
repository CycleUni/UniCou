/** Uniform error responses (SDD §9.1): { error: { code, ...extra } }. */
import type { Context, ErrorHandler, NotFoundHandler } from 'hono';
import { HTTPException } from 'hono/http-exception';
import { routePath } from 'hono/route';
import type { AppEnv } from '../env';
import { captureError } from '../lib/sentry';
import { AppError, ERROR_CODES, type ErrorCode, type ErrorExtra } from '../lib/errors';

function body(c: Context<AppEnv>, code: ErrorCode, extra?: ErrorExtra): { error: Record<string, unknown> } {
  c.set('errorCode', code);
  return { error: { ...extra, code } };
}

const isDev = (c: Context<AppEnv>): boolean => c.env.ENVIRONMENT === 'development' || c.env.ENVIRONMENT === 'test';

export const errorHandler: ErrorHandler<AppEnv> = (err, c) => {
  if (err instanceof AppError) {
    if (err.status >= 500) logError(c, err);
    const res = c.json(body(c, err.code, err.extra), err.status);
    for (const [k, v] of Object.entries(err.headers ?? {})) res.headers.set(k, v);
    return res;
  }
  if (err instanceof HTTPException) {
    // Hono-internal (e.g. malformed request); never leak its message.
    const code: ErrorCode =
      err.status === 413 ? 'common.errPayloadTooLarge' : err.status === 404 ? 'common.errNotFound' : 'common.errValidation';
    return c.json(body(c, code), ERROR_CODES[code]);
  }
  logError(c, err);
  return c.json(body(c, 'common.errInternal', isDev(c) && err instanceof Error ? { stack: err.stack } : undefined), 500);
};

export const notFound: NotFoundHandler<AppEnv> = (c) => c.json(body(c, 'common.errNotFound'), 404);

function logError(c: Context<AppEnv>, err: unknown): void {
  captureError(err, { userId: c.get('userId'), route: routePath(c, -1), requestId: c.get('requestId') });
  console.error(
    JSON.stringify({
      level: 'error',
      ...(c.get('requestId') !== undefined ? { request_id: c.get('requestId') } : {}),
      method: c.req.method,
      route: routePath(c, -1),
      code: err instanceof AppError ? err.code : 'common.errInternal',
      err: err instanceof Error ? `${err.name}: ${err.message}` : String(err),
    }),
  );
}
