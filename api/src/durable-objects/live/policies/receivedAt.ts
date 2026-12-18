/**
 * The clock a deadline check runs on. The Worker stamps `receivedAt` when a request arrives; by the time the DO
 * (possibly cold, possibly queued behind other work) looks at it, the DO clock may be past a deadline the student
 * beat. The check uses the earlier of the DO clock and `receivedAt` plus a small tolerance for clock skew between
 * the two machines. A stamp from the future, or one older than LIVE_RECEIVED_MAX_LAG_MS, is not trusted (the DO
 * clock decides), so a stale or skewed stamp can only help by a bounded amount.
 */
import { POLICY } from '../../../lib/policy';

export function deadlineClock(doNow: number, receivedAt: number | undefined): number {
  if (receivedAt === undefined || !Number.isFinite(receivedAt)) return doNow;
  const lag = doNow - receivedAt;
  if (lag < 0 || lag > POLICY.LIVE_RECEIVED_MAX_LAG_MS) return doNow;
  return Math.min(doNow, receivedAt + POLICY.LIVE_RECEIVED_TOLERANCE_MS);
}
