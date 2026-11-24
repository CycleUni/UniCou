/** Flush retry backoff (SDD §10.3.6): 1 s × 2^attempts, capped at 5 min, ±20 % jitter. */
import { POLICY } from '../../../lib/policy';

export function backoffDelay(attempts: number, rand: () => number = Math.random): number {
  const b = POLICY.LIVE_FLUSH_BACKOFF;
  const base = Math.min(b.maxMs, b.initialMs * 2 ** Math.max(0, attempts - 1));
  const jitter = 1 + (rand() * 2 - 1) * b.jitter;
  return Math.round(base * jitter);
}

export function flushJitter(rand: () => number = Math.random): number {
  return Math.floor(rand() * POLICY.LIVE_FLUSH_JITTER_MS);
}
