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
