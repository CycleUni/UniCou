/**
 * Scheduled attendance open (cron `* * * * *`, T-ATT-09, SDD §10.5, §22.17). Due `scheduled` sheets of schedules
 * whose `auto_open` is on are opened through openAttendance() — the same path as a manual open — so the CourseLive
 * DO writes `scheduled → open` with its conditional UPDATE (a sheet deleted or opened meanwhile is simply skipped).
 *
 * One run:
 *  1. cancels (missed) every due sheet whose window has passed — scheduled time + on_time + late +
 *     ATT_SCHEDULE_LAG_GRACE — or whose course was deleted or archived (SDD §22.11). This applies with auto_open off
 *     too: a pre-made sheet the teacher never opened does not linger as `scheduled`;
 *  2. picks the openable sheets: auto_open on, no sheet live in the course (A-10) and no earlier due sheet of the
 *     course ahead of it. Sheets that must wait are filtered out in SQL, so they never take a slot of the batch
 *     (they used to sort first, by their old scheduled time, and could crowd out the 08:10 wave);
 *  3. opens up to ATT_SCHEDULE_BATCH_LIMIT of them, ATT_SCHEDULE_OPEN_CONCURRENCY at a time (different courses
 *     are different DOs, so they open in parallel; at most one sheet per course is in a batch).
 *
 * Window: the DO measures it from min(actual open, scheduled time + ATT_SCHEDULE_LAG_GRACE). Normal cron lag
 * (≤ 60 s plus the batch) therefore never shortens it, while a sheet that had to wait — for another sheet, for a
 * backlog — keeps the teacher's deadlines (shifted by at most the grace) instead of a fresh full window.
 */
import { and, asc, eq, isNull, lte, or, sql } from 'drizzle-orm';
import { attendanceSchedules, attendanceSessions, courses, createDb, runBatch } from '../db';
import type { Env } from '../env';
import { forEachLimit } from '../lib/concurrency';
import { isAppError } from '../lib/errors';
import { POLICY } from '../lib/policy';
import { inList, outer } from '../lib/sql';
import { now } from '../lib/time';
import { LIVE_STATUSES, openAttendance } from '../services/attendance/attendance';

export interface ScheduledOpenReport {
  /** Due auto-open sheets after the missed ones were cancelled. */
  due: number;
  opened: number;
  /** Left `scheduled` for a later minute: another sheet of the course is live or ahead of it. */
  waiting: number;
  missed: number;
  failed: number;
  /** More openable sheets than one batch: the rest go next minute. */
  backlog: boolean;
}

interface DueRow {
  id: string;
  course_id: string;
  scheduled_open_at: number;
  total: number;
}

const GRACE = POLICY.ATT_SCHEDULE_LAG_GRACE;

export async function scheduledAttendanceOpen(env: Env): Promise<ScheduledOpenReport> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const s = attendanceSessions;

  // 1) Missed: the whole window (plus the lag grace) has passed, or the course is gone or archived.
  const missed = await db
    .update(s)
    .set({ status: 'cancelled', statusChangedAt: t })
    .where(
      and(
        eq(s.status, 'scheduled'),
        isNull(s.deletedAt),
        lte(s.scheduledOpenAt, t),
        or(
          sql`${s.scheduledOpenAt} + (${s.onTimeMin} + ${s.lateMin}) * 60000 + ${GRACE} <= ${t}`,
          sql`${s.courseId} IN (SELECT ${courses.id} FROM ${courses} WHERE ${courses.deletedAt} IS NOT NULL OR ${courses.archivedAt} IS NOT NULL)`,
        ),
      ),
    )
    .returning({ id: s.id, course_id: s.courseId });
  for (const r of missed)
    console.warn(JSON.stringify({ level: 'warn', msg: 'attendance.schedule_missed', attendance_id: r.id, course_id: r.course_id }));

  // 2) Openable: due, auto-open, nothing live in the course and nothing due ahead of it in the course.
  const autoOpen = sql`${s.scheduleId} IN (SELECT ${attendanceSchedules.id} FROM ${attendanceSchedules}
    WHERE ${attendanceSchedules.autoOpen} = 1 AND ${attendanceSchedules.deletedAt} IS NULL)`;
  const due = and(eq(s.status, 'scheduled'), isNull(s.deletedAt), lte(s.scheduledOpenAt, t), autoOpen);
  const [[dueRow], rows] = await runBatch(db, [
    db
      .select({ n: sql<number>`COUNT(*)` })
      .from(s)
      .where(due),
    db
      .select({
        id: s.id,
        course_id: s.courseId,
        scheduled_open_at: sql<number>`${s.scheduledOpenAt}`,
        total: sql<number>`COUNT(*) OVER ()`,
      })
      .from(s)
      .where(
        and(
          due,
          // Raw table aliases: drizzle's alias() renders only its name inside a sql`` fragment.
          sql`NOT EXISTS (SELECT 1 FROM attendance_sessions l WHERE l.course_id = ${outer(s.courseId)}
                AND ${inList(sql`l.status`, LIVE_STATUSES)})`,
          sql`NOT EXISTS (SELECT 1 FROM attendance_sessions e WHERE e.course_id = ${outer(s.courseId)} AND e.status = 'scheduled'
                AND e.deleted_at IS NULL AND e.scheduled_open_at <= ${t}
                AND e.schedule_id IN (SELECT ${attendanceSchedules.id} FROM ${attendanceSchedules}
                      WHERE ${attendanceSchedules.autoOpen} = 1 AND ${attendanceSchedules.deletedAt} IS NULL)
                AND (e.scheduled_open_at < ${outer(s.scheduledOpenAt)}
                     OR (e.scheduled_open_at = ${outer(s.scheduledOpenAt)} AND e.id < ${outer(s.id)})))`,
        ),
      )
      .orderBy(asc(s.scheduledOpenAt), asc(s.id))
      .limit(POLICY.ATT_SCHEDULE_BATCH_LIMIT),
  ]);
  const batch = rows as DueRow[];
  const openable = batch[0]?.total ?? 0;
  const dueCount = dueRow?.n ?? 0;
  const report: ScheduledOpenReport = {
    due: dueCount,
    opened: 0,
    waiting: Math.max(0, dueCount - openable),
    missed: missed.length,
    failed: 0,
    backlog: openable > batch.length,
  };

  // 3) Open in parallel, bounded.
  await forEachLimit(batch, POLICY.ATT_SCHEDULE_OPEN_CONCURRENCY, async (r) => {
    try {
      await openAttendance(env, r.id, { anchorAt: r.scheduled_open_at + GRACE });
      report.opened++;
    } catch (e) {
      // A teacher opened another sheet between the query and the DO call (A-10): retried next minute.
      if (isAppError(e) && e.code === 'attendance.errAnotherOpen') {
        report.waiting++;
        return;
      }
      report.failed++;
      console.error(
        JSON.stringify({
          level: 'error',
          msg: 'attendance.schedule_open_failed',
          attendance_id: r.id,
          course_id: r.course_id,
          err: isAppError(e) ? e.code : String(e),
        }),
      );
    }
  });
  return report;
}
