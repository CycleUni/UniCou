/**
 * Daily consistency check (cron `0 19 * * *` = 03:00 Taipei, SDD §19). Read-only:
 *  - closed sheets settled in the last 48 h: D1 rows with rev ≥ 1 must equal record_count;
 *  - closed activities settled in the last 48 h: D1 rows of the current run must equal response_count and
 *    submission_count, counted the way the DO sealed them (units/activity.ts, units/peer.ts verifyStmts):
 *    responses / submissions for most kinds; for peer, review rows / distinct reviewers in peer_reviews. Deleted activities
 *    and courses are skipped: cleanup removes their guests' answers, so their sealed counts no longer apply;
 *  - sheets and activities still live past their hard cap (the sweeper should have handled them).
 * Each query reads the oldest CRON_BATCH_LIMIT rows first and says so (`truncated`) when more were left.
 * Findings are logged at error level (→ Workers Logs / Sentry alerting); nothing is repaired here.
 */
import { and, asc, eq, gte, inArray, isNull, lt, ne, notInArray, or, sql, type AnyColumn } from 'drizzle-orm';
import { activities, attendanceRecords, attendanceSessions, createDb, peerReviews, responses, submissions, runBatch } from '../db';
import type { Env } from '../env';
import { POLICY } from '../lib/policy';
import { outer } from '../lib/sql';
import { DAY, MINUTE, now } from '../lib/time';
import { deletedCourseIds } from './deletedData';

export interface ConsistencyReport {
  checked: number;
  mismatches: string[];
  overdue: string[];
  /** True when a query hit CRON_BATCH_LIMIT: rows past the limit (oldest first are checked) were not looked at this run. */
  truncated: boolean;
}

export async function consistencyCheck(env: Env): Promise<ConsistencyReport> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const s = attendanceSessions;
  const r = attendanceRecords;
  const a = activities;
  const resp = responses;
  const sub = submissions;
  const pr = peerReviews;
  const settling = ['closing', 'flushing', 'flush_failed'] as const;
  const stuckBefore = t - POLICY.LIVE_FLUSH_FAILED_AFTER * 6;
  // Grace past hard_close_at. D1's activities.hard_close_at is only as fresh as the sweeper keeps it: if the
  // DO may move the deadline later without writing D1 (an idle-based deadline), the per-minute sweeper copies
  // the DO's value back once D1's copy expires. So a unit still in use is flagged here only when the sweeper
  // has not reached it within this margin — which is itself the fault this check exists to surface.
  const capMargin = POLICY.LIVE_SWEEP_STUCK_AFTER * 5;
  const isPeer = sql`${outer(a.kind)} = 'peer'`;
  const run = (c: { activityId: AnyColumn; runNo: AnyColumn }) => sql`${c.activityId} = ${outer(a.id)} AND ${c.runNo} = ${outer(a.runNo)}`;
  // One row past the limit tells whether the query was cut short.
  const LIMIT = POLICY.CRON_BATCH_LIMIT + 1;
  const [sheetsAll, overdueSheetsAll, actsAll, overdueActsAll] = await runBatch(db, [
    db
      .select({
        id: s.id,
        expected: s.recordCount,
        actual: sql<number>`(SELECT COUNT(*) FROM ${r} WHERE ${r.attendanceId} = ${outer(s.id)} AND ${r.rev} >= 1)`,
      })
      .from(s)
      .where(and(eq(s.status, 'closed'), gte(s.flushedAt, t - 2 * DAY), ne(s.mode, 'manual')))
      .orderBy(asc(s.flushedAt), asc(s.id))
      .limit(LIMIT),
    db
      .select({ id: s.id })
      .from(s)
      .where(
        or(
          and(eq(s.status, 'open'), lt(s.openedAt, t - POLICY.ATT_WINDOW_MAX_MIN * MINUTE - capMargin)),
          and(inArray(s.status, settling), lt(s.statusChangedAt, stuckBefore)),
        ),
      )
      .orderBy(asc(s.statusChangedAt), asc(s.id))
      .limit(LIMIT),
    db
      .select({
        id: a.id,
        expected: a.responseCount,
        actual: sql<number>`CASE WHEN ${isPeer}
          THEN (SELECT COUNT(*) FROM ${pr} WHERE ${run(pr)})
          ELSE (SELECT COUNT(*) FROM ${resp} WHERE ${run(resp)}) END`,
        expectedSub: a.submissionCount,
        actualSub: sql<number>`CASE WHEN ${isPeer}
          THEN (SELECT COUNT(DISTINCT ${pr.reviewerId}) FROM ${pr} WHERE ${run(pr)})
          ELSE (SELECT COUNT(*) FROM ${sub} WHERE ${run(sub)}) END`,
      })
      .from(a)
      .where(and(eq(a.status, 'closed'), gte(a.flushedAt, t - 2 * DAY), isNull(a.deletedAt), notInArray(a.courseId, deletedCourseIds(db))))
      .orderBy(asc(a.flushedAt), asc(a.id))
      .limit(LIMIT),
    db
      .select({ id: a.id })
      .from(a)
      .where(
        or(
          and(eq(a.status, 'open'), lt(a.hardCloseAt, t - capMargin)),
          and(inArray(a.status, settling), lt(a.statusChangedAt, stuckBefore)),
        ),
      )
      .orderBy(asc(a.statusChangedAt), asc(a.id))
      .limit(LIMIT),
  ]);
  const truncated = [sheetsAll, overdueSheetsAll, actsAll, overdueActsAll].some((x) => x.length > POLICY.CRON_BATCH_LIMIT);
  const sheets = sheetsAll.slice(0, POLICY.CRON_BATCH_LIMIT);
  const overdueSheets = overdueSheetsAll.slice(0, POLICY.CRON_BATCH_LIMIT);
  const acts = actsAll.slice(0, POLICY.CRON_BATCH_LIMIT);
  const overdueActs = overdueActsAll.slice(0, POLICY.CRON_BATCH_LIMIT);
  if (truncated) console.warn(JSON.stringify({ level: 'warn', msg: 'live.consistencyTruncated', limit: POLICY.CRON_BATCH_LIMIT }));
  const drift = (xs: { id: string; expected: number | null; actual: number }[]) =>
    xs.filter((x) => x.expected !== x.actual).map((x) => x.id);
  const sheetDrift = drift(sheets);
  const actDrift = acts.filter((x) => x.expected !== x.actual || x.expectedSub !== x.actualSub).map((x) => x.id);
  const lateSheets = overdueSheets.map((x) => x.id);
  const lateActs = overdueActs.map((x) => x.id);
  for (const id of sheetDrift) console.error(JSON.stringify({ level: 'error', msg: 'live.consistencyMismatch', attendance_id: id }));
  for (const id of actDrift) console.error(JSON.stringify({ level: 'error', msg: 'live.consistencyMismatch', activity_id: id }));
  for (const id of lateSheets) console.error(JSON.stringify({ level: 'error', msg: 'live.unsettledPastCap', attendance_id: id }));
  for (const id of lateActs) console.error(JSON.stringify({ level: 'error', msg: 'live.unsettledPastCap', activity_id: id }));
  return {
    checked: sheets.length + acts.length,
    mismatches: [...sheetDrift, ...actDrift],
    overdue: [...lateSheets, ...lateActs],
    truncated,
  };
}
