/** Uniform error responses (SDD §9.1): { error: { code, ...extra } }. */
import type { Context, ErrorHandler, NotFoundHandler } from 'hono';
import { HTTPException } from 'hono/http-exception';
import { routePath } from 'hono/route';
import type { AppEnv } from '../env';
import { limitErrorOf } from '../lib/caps';
import { captureError } from '../lib/sentry';
import { AppError, ERROR_CODES, type ErrorCode, type ErrorExtra } from '../lib/errors';

function body(c: Context<AppEnv>, code: ErrorCode, extra?: ErrorExtra): { error: Record<string, unknown> } {
  c.set('errorCode', code);
  return { error: { ...extra, code } };
}

/** A stack trace in the 500 body only when EXPOSE_STACK=1 is set on purpose (local `.dev.vars`, the tests); never by ENVIRONMENT alone. */
const exposeStack = (c: Context<AppEnv>): boolean => c.env.EXPOSE_STACK === '1';

export const errorHandler: ErrorHandler<AppEnv> = (thrown, c) => {
  const err = limitErrorOf(thrown) ?? thrown;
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
  return c.json(body(c, 'common.errInternal', exposeStack(c) && err instanceof Error ? { stack: err.stack } : undefined), 500);
};

export const notFound: NotFoundHandler<AppEnv> = (c) => c.json(body(c, 'common.errNotFound'), 404);

function logError(c: Context<AppEnv>, err: unknown): void {
  // common.errUnavailable is a designed degradation answer (UniAuth unreachable past the grace period, the
  // breaker open, the DB down), not a fault in this code: still captured so it stays visible in Sentry, but
  // at warning level with a reason tag to filter and rate-alert on, so one transient blip does not page.
  // A sustained outage still shows as a rising warning rate under its reason (uniauth_stale /
  // uniauth_unreachable / uniauth_refused / uniauth_breaker / db).
  const unavailable = err instanceof AppError && err.code === 'common.errUnavailable';
  const reason = unavailable && typeof err.extra?.reason === 'string' ? err.extra.reason : undefined;
  captureError(err, {
    userId: c.get('userId'),
    route: routePath(c, -1),
    ...(unavailable ? { level: 'warning' as const, tags: { reason: reason ?? 'unavailable' } } : {}),
  });
  console.error(
    JSON.stringify({
      level: unavailable ? 'warn' : 'error',
      ...(reason === undefined ? {} : { reason }),
      method: c.req.method,
      route: routePath(c, -1),
      code: err instanceof AppError ? err.code : 'common.errInternal',
      err: err instanceof Error ? `${err.name}: ${err.message}` : String(err),
      ...causeOf(err),
    }),
  );
}

/**
 * What a wrapper such as Drizzle's "Failed query" hides: the messages (and Postgres error codes) of the errors it wraps,
 * so a refused connection, a timeout or a missing column can be told apart in the logs. Messages only, never parameters.
 */
function causeOf(err: unknown): { cause?: string[] } {
  const out: string[] = [];
  let cur: unknown = err instanceof Error ? err.cause : undefined;
  for (let i = 0; cur !== undefined && cur !== null && i < 4; i++) {
    if (!(cur instanceof Error)) {
      out.push(typeof cur === 'string' ? cur.slice(0, 200) : typeof cur);
      break;
    }
    const code = (cur as { code?: unknown }).code;
    out.push(`${cur.name}${typeof code === 'string' ? ` [${code}]` : ''}: ${cur.message}`.slice(0, 300));
    cur = cur.cause;
  }
  return out.length > 0 ? { cause: out } : {};
}
