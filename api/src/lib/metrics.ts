/** Analytics Engine writers (SDD §19). Failures are swallowed: metrics must never break a request. */
import type { Env } from '../env';

export interface ApiMetric {
  route: string;
  method: string;
  status: number;
  errorCode: string;
  ms: number;
  d1Queries: number;
}

export function statusClass(status: number): string {
  return `${Math.floor(status / 100)}xx`;
}

/** blobs = [route, method, status_class, error_code]; doubles = [ms, d1_queries]; index = route. */
export function writeApiMetric(env: Env, m: ApiMetric): void {
  try {
    env.UNICOU_API_METRICS.writeDataPoint({
      blobs: [m.route, m.method, statusClass(m.status), m.errorCode],
      doubles: [m.ms, m.d1Queries],
      indexes: [m.route.slice(0, 96)],
    });
  } catch {
    // Analytics Engine is best-effort.
  }
}

/** Queue consumers: blobs = [queue route, "QUEUE", outcome, event type]; doubles = [0, 0] (same shape as writeApiMetric). */
export function writeQueueMetric(env: Env, queue: string, outcome: string, type: string): void {
  try {
    env.UNICOU_API_METRICS.writeDataPoint({
      blobs: [`queue:${queue}`, 'QUEUE', outcome, type],
      doubles: [0, 0],
      indexes: [`queue:${queue}`],
    });
  } catch {
    // Analytics Engine is best-effort.
  }
}
