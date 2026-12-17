/**
 * When the time-driven jobs next have work (where the JobAlarm sets its alarm). One query, run when the alarm fires,
 * after the jobs of a due run and by the hourly reconcile. Each branch mirrors what a job looks for, so a time earlier than needed only costs one
 * extra run, and a time later than needed would delay that job: keep the branches in step with
 *   - jobs/scheduledAttendance.ts (open and cancel `scheduled` sheets),
 *   - jobs/scheduledActivities.ts (scheduled play, stale claims) and services/exams/windows.ts scheduledMakeups(),
 *   - jobs/liveSweeper.ts (open units past their deadline, units stuck settling, teardowns to retry).
 * A time at or before `t` means "due now".
 */
import { sql } from 'drizzle-orm';
import { createDb } from '../db';
import type { Env } from '../env';
import { POLICY } from '../lib/policy';

/** Nothing scheduled anywhere: no alarm until a wake or the hourly reconcile. */
export const NOTHING_DUE = Number.MAX_SAFE_INTEGER;

export async function nextDueAt(env: Env, t: number): Promise<number> {
  const db = createDb(env.UNICOU_DB);
  const stuck = POLICY.LIVE_SWEEP_STUCK_AFTER;
  const overdue = POLICY.LIVE_SUBMIT_GRACE_MS + POLICY.LIVE_SWEEP_STUCK_AFTER;
  const grace = POLICY.ATT_SCHEDULE_LAG_GRACE;
  const none = NOTHING_DUE;
  // One scalar subquery per table, folded with the multi-argument LEAST. COALESCE: LEAST ignores a NULL, but a table with no due row is the `none` sentinel. Raw names: drizzle's sql`` renders columns unqualified (see lib/sql.ts outer()).
  const [row] = await db
    .select({
      due: sql<number>`LEAST(
      -- Attendance sheets.
      COALESCE((
        SELECT MIN(CASE
                 -- Scheduled. Before their time: the open. After it, an auto-open sheet still scheduled waits for another
                 -- sheet of the course (due now); one the teacher opens by hand is cancelled when its window has passed.
                 WHEN s.status = 'scheduled' THEN
                   CASE
                     WHEN s.scheduled_open_at > ${t}::bigint THEN s.scheduled_open_at
                     WHEN EXISTS (SELECT 1 FROM attendance_schedules sc WHERE sc.id = s.schedule_id AND sc.auto_open = 1
                                    AND sc.deleted_at IS NULL) THEN ${t}::bigint
                     ELSE s.scheduled_open_at + (s.on_time_min + s.late_min) * 60000 + ${grace}::bigint
                   END
                 WHEN s.status = 'open' THEN s.closes_at + ${overdue}::bigint
                 ELSE s.status_changed_at + ${stuck}::bigint
               END)
          FROM attendance_sessions s
         WHERE (s.status = 'scheduled' AND s.deleted_at IS NULL AND s.scheduled_open_at IS NOT NULL)
            OR (s.status = 'open' AND s.closes_at IS NOT NULL)
            OR s.status IN ('closing', 'flushing', 'flush_failed')
      ), ${none}::bigint),
      -- Activities.
      COALESCE((
        SELECT MIN(CASE
                 -- Scheduled play: the open time (past it and still scheduled = a failed open, retried).
                 WHEN a.status = 'scheduled' THEN a.scheduled_open_at
                 -- A claim (ready with the schedule still set) is put back once it is stale.
                 WHEN a.status = 'ready' THEN a.status_changed_at + ${POLICY.ACTIVITY_SCHEDULE_CLAIM_STALE}::bigint
                 WHEN a.status = 'open' THEN LEAST(
                   COALESCE(a.hard_close_at, ${none}::bigint),
                   CASE WHEN a.ends_at IS NOT NULL AND a.general_ended_at IS NULL AND a.makeup_base_json IS NULL
                        THEN a.ends_at + ${overdue}::bigint ELSE ${none}::bigint END)
                 ELSE a.status_changed_at + ${stuck}::bigint
               END)
          FROM activities a
         WHERE (a.status IN ('scheduled', 'ready') AND a.deleted_at IS NULL AND a.scheduled_open_at IS NOT NULL)
            OR a.status = 'open'
            OR a.status IN ('closing', 'flushing', 'flush_failed')
      ), ${none}::bigint),
      -- A deleted or archived course that still has open units: its teardown failed, retried.
      COALESCE((
        SELECT ${t}::bigint FROM courses c
         WHERE (c.deleted_at IS NOT NULL OR c.archived_at IS NOT NULL)
           AND (EXISTS (SELECT 1 FROM activities x WHERE x.course_id = c.id AND x.status = 'open')
                OR EXISTS (SELECT 1 FROM attendance_sessions y WHERE y.course_id = c.id AND y.status = 'open'))
         LIMIT 1
      ), ${none}::bigint),
      -- Make-up periods (T-EXAM-14): the start of one still ahead; one already running while the class still writes the
      -- exam opens when the class's time ends.
      COALESCE((
        SELECT MIN(CASE WHEN w.makeup_starts_at > ${t}::bigint THEN w.makeup_starts_at
                        ELSE COALESCE(e.ends_at, e.hard_close_at, ${t}::bigint) END)
          FROM exam_windows w JOIN activities e ON e.id = w.activity_id AND e.run_no = w.run_no
         WHERE w.makeup_starts_at IS NOT NULL AND w.makeup_ends_at > ${t}::bigint AND e.kind = 'exam' AND e.deleted_at IS NULL
           AND e.first_revealed_at IS NULL
           AND (w.makeup_starts_at > ${t}::bigint OR (e.status = 'open' AND e.makeup_base_json IS NULL))
      ), ${none}::bigint)
    )`,
    })
    .from(sql`(SELECT 1) AS one`);
  return row === undefined || row.due >= none ? NOTHING_DUE : row.due;
}
