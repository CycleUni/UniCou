/**
 * Daily consistency check (cron `0 19 * * *` = 03:00 Taipei, SDD §19). Read-only:
 *  - closed sheets settled in the last 48 h: D1 rows with rev ≥ 1 must equal record_count;
 *  - units still live past their hard cap (the sweeper should have handled them).
 * Findings are logged at error level (→ Workers Logs / Sentry alerting); nothing is repaired here.
 */
import type { Env } from '../env';
import { POLICY } from '../lib/policy';
import { DAY, now } from '../lib/time';

export interface ConsistencyReport {
  checked: number;
  mismatches: string[];
  overdue: string[];
}

export async function consistencyCheck(env: Env): Promise<ConsistencyReport> {
  const t = now();
  const [closed, overdue, closedActs] = await env.DB.batch([
    env.DB.prepare(
      `SELECT s.id, s.record_count, (SELECT COUNT(*) FROM attendance_records r WHERE r.attendance_id = s.id AND r.rev >= 1) AS actual
         FROM attendance_sessions s WHERE s.status = 'closed' AND s.flushed_at >= ? AND s.mode <> 'manual' LIMIT ?`,
    ).bind(t - 2 * DAY, POLICY.CRON_BATCH_LIMIT),
    env.DB.prepare(
      `SELECT id FROM attendance_sessions
        WHERE (status = 'open' AND opened_at < ?1) OR (status IN ('closing', 'flushing', 'flush_failed') AND status_changed_at < ?2) LIMIT ?3`,
    ).bind(
      t - POLICY.ATT_WINDOW_MAX_MIN * 60_000 - POLICY.LIVE_SWEEP_STUCK_AFTER * 5,
      t - POLICY.LIVE_FLUSH_FAILED_AFTER * 6,
      POLICY.CRON_BATCH_LIMIT,
    ),
  ]);
  const rows = [
    ...((closed?.results ?? []) as { id: string; record_count: number; actual: number }[]),
    ...((closedActs?.results ?? []) as { id: string; record_count: number; actual: number }[]),
  ];
  const mismatches = rows.filter((r) => r.record_count !== r.actual).map((r) => r.id);
  const late = ((overdue?.results ?? []) as { id: string }[]).map((r) => r.id);
  for (const id of mismatches) console.error(JSON.stringify({ level: 'error', msg: 'live.consistencyMismatch', attendance_id: id }));
  for (const id of late) console.error(JSON.stringify({ level: 'error', msg: 'live.unsettledPastCap', attendance_id: id }));
  return { checked: rows.length, mismatches, overdue: late };
}
