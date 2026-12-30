/**
 * Sentry options (SDD §19, §7 #28). No PII (sendDefaultPii stays at its default, off): only the user id is attached; request bodies, cookies and
 * headers are dropped, and so is the address: a path or query can hold a secret or a name (the calendar feed's token, an admin's
 * search); the `route` tag says which route it was. Without SENTRY_DSN the SDK stays disabled (local dev, tests).
 */
import { AsyncLocalStorage } from 'node:async_hooks';
import * as Sentry from '@sentry/cloudflare';
import { wrapRequestHandler } from '@sentry/cloudflare/request';
import type { Env } from '../env';

export function sentryOptions(env: Env): Sentry.CloudflareOptions {
  return {
    dsn: env.SENTRY_DSN,
    enabled: Boolean(env.SENTRY_DSN),
    environment: env.ENVIRONMENT,
    release: env.UNICOU_VERSION_METADATA.id,
    // No tracesSampleRate, not even 0: with it set the SDK makes spans for everything, and a caller's `sentry-trace` header can have
    // them sent, addresses included (beforeSend sees errors only).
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

interface Served {
  request: Request;
  env: Env;
  ctx: ExecutionContext;
}
const served = new AsyncLocalStorage<Served>();

/**
 * Answer a request so that `captureError` can report from anywhere in it, and what [respond] throws is reported too. Used instead of
 * Sentry's own wrapper, which sets up scopes, a span and a flush for every request: milliseconds of CPU time in a young isolate, for
 * the few requests that fail. Here Sentry starts when there is something to report, so an event has no breadcrumbs.
 */
export function withErrorReports(request: Request, env: Env, ctx: ExecutionContext, respond: () => Promise<Response>): Promise<Response> {
  return served.run({ request, env, ctx }, async () => {
    try {
      return await respond();
    } catch (e) {
      captureError(e, {});
      throw e;
    }
  });
}

/** Runs [send] with Sentry ready: at once in a job or a Durable Object, which Sentry wraps; behind the response in a request. */
function withSentryReady(send: () => void): void {
  const at = served.getStore();
  if (!at) {
    send();
    return;
  }
  if (!at.env.SENTRY_DSN) return;
  // A bare request: the event keeps nothing but the method, and the real one's body may be read already.
  const request = new Request(at.request.url, { method: at.request.method });
  at.ctx.waitUntil(
    wrapRequestHandler({ options: sentryOptions(at.env), request: request, context: at.ctx }, () => {
      // Those gathered outside any scope belong to other requests.
      Sentry.getIsolationScope().clearBreadcrumbs();
      send();
      return new Response(null);
    }),
  );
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
  withSentryReady(() => {
    Sentry.withScope((scope) => {
      if (ctx.route) scope.setTag('route', ctx.route);
      for (const [k, v] of Object.entries(ctx.tags ?? {})) scope.setTag(k, v);
      if (ctx.level) scope.setLevel(ctx.level);
      if (ctx.userId) scope.setUser({ id: ctx.userId });
      Sentry.captureException(err);
    });
  });
}
