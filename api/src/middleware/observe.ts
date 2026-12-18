/**
 * Per-request structured log line + Analytics Engine point (SDD §19). Runs first,
 * so throttled and rejected requests are measured too. Metrics are written after the response.
 */
import type { MiddlewareHandler } from 'hono';
import { routePath } from 'hono/route';
import { statementsSent } from '../db';
import type { AppEnv } from '../env';
import { log } from '../lib/log';
import { writeApiMetric } from '../lib/metrics';
import { pickRequestId, runWithRequestId } from '../lib/requestId';
import { now as nowMs } from '../lib/time';

/** Share of 2xx / 3xx GET requests that get a log line (metrics are always written). */
const OK_GET_LOG_SAMPLE = 0.1;

export const observe = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const started = Date.now();
  c.set('receivedAt', nowMs());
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
    // Successful reads are the bulk of the traffic: log about one in ten of them (every 4xx / 5xx and every write stays).
    if (status >= 400 || c.req.method !== 'GET' || Math.random() < OK_GET_LOG_SAMPLE)
      log(status >= 500 ? 'error' : 'info', {
        route,
        method: c.req.method,
        status,
        ms,
        ...(c.get('userId') !== undefined ? { user_id: c.get('userId') } : {}),
        ...(code !== undefined ? { code } : {}),
      });
    writeApiMetric(c.env, { route, method: c.req.method, status, errorCode: code ?? '', ms, d1Queries: statementsSent() });
  });
};
