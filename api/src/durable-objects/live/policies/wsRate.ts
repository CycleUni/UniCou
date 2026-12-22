/** Per-connection message budget (SDD §7 #27): WS_MSG_LIMIT messages per window, fixed window. */
import { POLICY } from '../../../lib/policy';

export interface WindowState {
  start: number;
  count: number;
}

export function wsAllow(state: WindowState, now: number): { allowed: boolean; state: WindowState } {
  const { limit, windowMs } = POLICY.WS_MSG_LIMIT;
  const s = now - state.start >= windowMs ? { start: now, count: 0 } : state;
  const next = { start: s.start, count: s.count + 1 };
  return { allowed: next.count <= limit, state: next };
}

/**
 * Whether this window state must be written back to the socket attachment now. Below half the limit the
 * count lives only in memory: a hibernation or eviction inside the window forgets at most that many
 * messages, and reaching either takes an idle socket (the window has then run out anyway) or a restart —
 * a sender flooding at the limit keeps the object awake and crosses the threshold, after which every
 * message persists, so the limit itself is always enforced from durable state. Messages that change
 * another attachment field persist regardless, carrying the count with them.
 */
export function wsRatePersist(state: WindowState): boolean {
  return state.count * 2 >= POLICY.WS_MSG_LIMIT.limit;
}
