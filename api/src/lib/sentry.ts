/**
 * Sentry options (SDD §19, §7 #28). No PII (sendDefaultPii stays at its default, off): only the user id is attached; request bodies, cookies and
 * headers are dropped. Without SENTRY_DSN the SDK stays disabled (local dev, tests).
 */
import * as Sentry from '@sentry/cloudflare';
import type { Env } from '../env';

export function sentryOptions(env: Env): Sentry.CloudflareOptions {
  return {
    dsn: env.SENTRY_DSN,
    enabled: Boolean(env.SENTRY_DSN),
    environment: env.ENVIRONMENT,
    release: env.UNICOU_VERSION_METADATA.id,
    tracesSampleRate: 0,
    beforeSend(event: Sentry.ErrorEvent): Sentry.ErrorEvent {
      if (event.request) {
        delete event.request.data;
        delete event.request.cookies;
        delete event.request.headers;
        delete event.request.query_string;
      }
      if (event.user) event.user = event.user.id === undefined ? {} : { id: event.user.id };
      return event;
    },
  };
}

/** Report an error with request context. Safe to call when Sentry is disabled. */
export function captureError(err: unknown, ctx: { userId?: string; route?: string; requestId?: string }): void {
  Sentry.withScope((scope) => {
    if (ctx.route) scope.setTag('route', ctx.route);
    if (ctx.requestId) scope.setTag('request_id', ctx.requestId);
    if (ctx.userId) scope.setUser({ id: ctx.userId });
    Sentry.captureException(err);
  });
}
