/** Flush retry backoff (SDD §10.3.6): 1 s × 2^attempts, capped at 5 min, ±20 % jitter. */
import { POLICY } from '../../../lib/policy';

export function backoffDelay(attempts: number, rand: () => number = Math.random): number {
  const b = POLICY.LIVE_FLUSH_BACKOFF;
  const base = Math.min(b.maxMs, b.initialMs * 2 ** Math.max(0, attempts - 1));
  const jitter = 1 + (rand() * 2 - 1) * b.jitter;
  return Math.round(base * jitter);
}

/**
 * Flush-start jitter for timer/hard-cap seals. `scale` follows the load sealing at once (units due in the
 * same evaluate, rows to flush): a lone small unit waits at most a quarter of the cap, a bell-time pile-up
 * spreads over up to four caps. Manual/session/course-deleted closes never jitter (see CourseLive.seal).
 */
export function flushJitter(rand: () => number = Math.random, scale = 1): number {
  return Math.floor(rand() * POLICY.LIVE_FLUSH_JITTER_MS * Math.min(4, Math.max(0.25, scale)));
}
