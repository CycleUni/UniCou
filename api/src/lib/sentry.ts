/**
 * Sentry options (SDD §19, §7 #28). No PII (sendDefaultPii stays at its default, off): only the user id is attached; request bodies, cookies and
 * headers are dropped, and so is the address: a path or query can hold a secret or a name (the calendar feed's token, an admin's
 * search); the `route` tag says which route it was. Without SENTRY_DSN the SDK stays disabled (local dev, tests).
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
      if (event.request) event.request = event.request.method === undefined ? {} : { method: event.request.method };
      delete event.transaction;
      // Fetch breadcrumbs carry whole URLs too (a school's roster API, signed links).
      for (const b of event.breadcrumbs ?? []) if (typeof b.data?.url === 'string') b.data.url = b.data.url.split('?')[0];
      if (event.user) event.user = event.user.id === undefined ? {} : { id: event.user.id };
      return event;
    },
  };
}

/**
 * Report an error with request context. Safe to call when Sentry is disabled.
 * [level] 'warning' keeps an expected degradation (e.g. common.errUnavailable while UniAuth is unreachable)
 * visible and filterable in Sentry without paging like a fault; [tags] carries its classification (reason).
 */
export function captureError(
  err: unknown,
  ctx: { userId?: string; route?: string; level?: 'error' | 'warning'; tags?: Record<string, string> },
): void {
  Sentry.withScope((scope) => {
    if (ctx.route) scope.setTag('route', ctx.route);
    for (const [k, v] of Object.entries(ctx.tags ?? {})) scope.setTag(k, v);
    if (ctx.level) scope.setLevel(ctx.level);
    if (ctx.userId) scope.setUser({ id: ctx.userId });
    Sentry.captureException(err);
  });
}
