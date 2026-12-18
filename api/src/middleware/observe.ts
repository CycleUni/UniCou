/**
 * Per-request structured log line + Analytics Engine point (SDD §19). Runs first,
 * so throttled and rejected requests are measured too. Metrics are written after the response.
 */
import type { MiddlewareHandler } from 'hono';
import { routePath } from 'hono/route';
import type { AppEnv } from '../env';
import { log } from '../lib/log';
import { writeApiMetric } from '../lib/metrics';
import { pickRequestId, runWithRequestId } from '../lib/requestId';

export const observe = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const started = Date.now();
  const requestId = pickRequestId(c.req.raw.headers);
  // Everything the request does (services, queue producers) logs under this id; nothing stores it.
  await runWithRequestId(requestId, async () => {
    await next();
    // A WebSocket upgrade (101) carries the socket: leave that response alone.
    if (c.res.status !== 101) {
      try {
        c.res.headers.set('X-Request-Id', requestId);
      } catch {
        // Immutable headers (a fetched or cached Response): rebuild the response.
        c.res = new Response(c.res.body, c.res);
        c.res.headers.set('X-Request-Id', requestId);
      }
    }
    const ms = Date.now() - started;
    const status = c.res.status;
    // Unmatched paths would explode metric cardinality; collapse them.
    const route = status === 404 && c.get('errorCode') === 'common.errNotFound' ? '(unmatched)' : routePath(c, -1);
    const code = c.get('errorCode');
    log(status >= 500 ? 'error' : 'info', {
      route,
      method: c.req.method,
      status,
      ms,
      ...(c.get('userId') !== undefined ? { user_id: c.get('userId') } : {}),
      ...(code !== undefined ? { code } : {}),
    });
    writeApiMetric(c.env, { route, method: c.req.method, status, errorCode: code ?? '', ms, d1Queries: 0 });
  });
};
