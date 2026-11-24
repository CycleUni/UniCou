/**
 * Per-request structured log line + Analytics Engine point (SDD §19). Runs right after requestId,
 * so throttled and rejected requests are measured too. Metrics are written after the response.
 */
import type { MiddlewareHandler } from 'hono';
import { routePath } from 'hono/route';
import type { AppEnv } from '../env';
import { log } from '../lib/log';
import { writeApiMetric } from '../lib/metrics';

export const observe = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const started = Date.now();
  await next();
  const ms = Date.now() - started;
  const status = c.res.status;
  // Unmatched paths would explode metric cardinality; collapse them.
  const route = status === 404 && c.get('errorCode') === 'common.errNotFound' ? '(unmatched)' : routePath(c);
  const code = c.get('errorCode');
  log(status >= 500 ? 'error' : 'info', {
    request_id: c.get('requestId'),
    route,
    method: c.req.method,
    status,
    ms,
    ...(c.get('userId') !== undefined ? { user_id: c.get('userId') } : {}),
    ...(code !== undefined ? { code } : {}),
  });
  writeApiMetric(c.env, { route, method: c.req.method, status, errorCode: code ?? '', ms, d1Queries: 0 });
};
