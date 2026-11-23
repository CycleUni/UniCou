/**
 * Scheduled attendance open (cron `* * * * *`, T-ATT-09, SDD §10.5). Due `scheduled` sheets are opened through
 * openAttendance() — the same path as a manual open — so the CourseLive DO writes `scheduled → open` with its
 * conditional UPDATE (a sheet deleted or opened meanwhile is simply skipped). The window starts at the actual
 * `opened_at`, so the cron's ≤ 60 s delay never shortens it.
 *  - another sheet still live in the course (A-10) → left `scheduled`, retried next minute;
 *  - the whole window (on_time + late) already passed, or the course was deleted or archived (SDD §22.11)
 *    → `cancelled` (missed).
 */
import type { Env } from '../env';
import { isAppError } from '../lib/errors';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
import { openAttendance } from '../services/attendance/attendance';

export interface ScheduledOpenReport {
  due: number;
  opened: number;
  waiting: number;
  missed: number;
  failed: number;
  backlog: boolean;
}

interface DueRow {
  id: string;
  course_id: string;
  scheduled_open_at: number;
  on_time_min: number;
  late_min: number;
  course_deleted_at: number | null;
  course_archived_at: number | null;
}

export async function scheduledAttendanceOpen(env: Env): Promise<ScheduledOpenReport> {
  const t = now();
  const { results } = await env.DB.prepare(
    `SELECT s.id, s.course_id, s.scheduled_open_at, s.on_time_min, s.late_min, c.deleted_at AS course_deleted_at,
            c.archived_at AS course_archived_at
       FROM attendance_sessions s JOIN courses c ON c.id = s.course_id
      WHERE s.status = 'scheduled' AND s.scheduled_open_at <= ? AND s.deleted_at IS NULL
      ORDER BY s.scheduled_open_at LIMIT ?`,
  )
    .bind(t, POLICY.CRON_BATCH_LIMIT + 1)
    .all<DueRow>();
  const batch = results.slice(0, POLICY.CRON_BATCH_LIMIT);
  const report: ScheduledOpenReport = {
    due: batch.length,
    opened: 0,
    waiting: 0,
    missed: 0,
    failed: 0,
    backlog: results.length > batch.length,
  };
  for (const r of batch) {
    const windowEnd = r.scheduled_open_at + (r.on_time_min + r.late_min) * 60_000;
    if (r.course_deleted_at !== null || r.course_archived_at !== null || t >= windowEnd) {
      await env.DB.prepare(
        `UPDATE attendance_sessions SET status = 'cancelled', status_changed_at = ? WHERE id = ? AND status = 'scheduled'`,
      )
        .bind(t, r.id)
        .run();
      report.missed++;
      console.warn(JSON.stringify({ level: 'warn', msg: 'attendance.schedule_missed', attendance_id: r.id, course_id: r.course_id }));
      continue;
    }
    try {
      await openAttendance(env, r.id, {});
      report.opened++;
    } catch (e) {
      if (isAppError(e) && e.code === 'attendance.errAnotherOpen') {
        report.waiting++;
        continue;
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
  }
  return report;
}
