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

/**
 * CourseLive metrics (UNICOU_LIVE_METRICS): blobs = [event, unit kind], doubles = [value, rows], index = event.
 * Events: `flush` (value = D1 turn ms, rows = rows written), `flush_failed` (value = attempts), `alarm_failed`
 * (value = failures in a row), `sockets` (value = open sockets), `connect` (value = open sockets after it),
 * `close_settled` (value = ms from effective end to verified closed, rows = sealed rows), `alarm_lag`
 * (value = ms the alarm fired after its scheduled time), `evaluate_queue` (value = ms an evaluate waited
 * behind other state-machine work, kind = targeted/full), `evaluate` (value = evaluate ms, rows = D1 round
 * trips it made, kind = targeted/full).
 */
export type LiveMetricEvent =
  'flush' | 'flush_failed' | 'alarm_failed' | 'sockets' | 'connect' | 'close_settled' | 'alarm_lag' | 'evaluate_queue' | 'evaluate';

export function writeLiveMetric(env: Env, event: LiveMetricEvent, value: number, kind = '', rows = 0): void {
  try {
    env.UNICOU_LIVE_METRICS.writeDataPoint({ blobs: [event, kind], doubles: [value, rows], indexes: [event] });
  } catch {
    // Analytics Engine is best-effort.
  }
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
