/**
 * Daily consistency check (cron `0 19 * * *` = 03:00 Taipei, SDD §19). Read-only:
 *  - closed sheets settled in the last 48 h: D1 rows with rev ≥ 1 must equal record_count;
 *  - units still live past their hard cap (the sweeper should have handled them).
 * Findings are logged at error level (→ Workers Logs / Sentry alerting); nothing is repaired here.
 */
import { and, eq, gte, inArray, lt, ne, or, sql } from 'drizzle-orm';
import { attendanceRecords, attendanceSessions, createDb } from '../db';
import type { Env } from '../env';
import { POLICY } from '../lib/policy';
import { outer } from '../lib/sql';
import { DAY, now } from '../lib/time';

export interface ConsistencyReport {
  checked: number;
  mismatches: string[];
  overdue: string[];
}

export async function consistencyCheck(env: Env): Promise<ConsistencyReport> {
  const t = now();
  const db = createDb(env.DB);
  const s = attendanceSessions;
  const r = attendanceRecords;
  const [rows, overdue] = await db.batch([
    db
      .select({
        id: s.id,
        record_count: s.recordCount,
        actual: sql<number>`(SELECT COUNT(*) FROM ${r} WHERE ${r.attendanceId} = ${outer(s.id)} AND ${r.rev} >= 1)`,
      })
      .from(s)
      .where(and(eq(s.status, 'closed'), gte(s.flushedAt, t - 2 * DAY), ne(s.mode, 'manual')))
      .limit(POLICY.CRON_BATCH_LIMIT),
    db
      .select({ id: s.id })
      .from(s)
      .where(
        or(
          and(eq(s.status, 'open'), lt(s.openedAt, t - POLICY.ATT_WINDOW_MAX_MIN * 60_000 - POLICY.LIVE_SWEEP_STUCK_AFTER * 5)),
          and(inArray(s.status, ['closing', 'flushing', 'flush_failed']), lt(s.statusChangedAt, t - POLICY.LIVE_FLUSH_FAILED_AFTER * 6)),
        ),
      )
      .limit(POLICY.CRON_BATCH_LIMIT),
  ]);
  const mismatches = rows.filter((x) => x.record_count !== x.actual).map((x) => x.id);
  const late = overdue.map((x) => x.id);
  for (const id of mismatches) console.error(JSON.stringify({ level: 'error', msg: 'live.consistencyMismatch', attendance_id: id }));
  for (const id of late) console.error(JSON.stringify({ level: 'error', msg: 'live.unsettledPastCap', attendance_id: id }));
  return { checked: rows.length, mismatches, overdue: late };
}
