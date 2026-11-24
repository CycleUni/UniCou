/**
 * Scheduled activity play (cron `* * * * *`, T-LIVE-14, SDD §10.3). Due `scheduled` activities are claimed with a
 * conditional `scheduled → ready` UPDATE (so a concurrent cancel or a second cron run cannot double-open) and then
 * played through openActivity() — the manual path. The countdown starts at the real open, and `scheduled_close_at`
 * becomes the remaining duration. A failed open puts the activity back to `scheduled` and is retried next minute until
 * its window has passed (or, with no close time, ACTIVITY_SCHEDULE_GRACE_MS after the open time), then it is `ready` again.
 */
import type { Env } from '../env';
import { isAppError } from '../lib/errors';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
import { openActivity } from '../services/activities/live';

export interface ScheduledPlayReport {
  due: number;
  opened: number;
  retry: number;
  missed: number;
  failed: number;
  backlog: boolean;
}

interface DueRow {
  id: string;
  course_id: string;
  scheduled_open_at: number;
  scheduled_close_at: number | null;
  course_deleted_at: number | null;
  course_archived_at: number | null;
}

const GRACE_MS = 10 * 60_000;

export async function scheduledActivityPlay(env: Env): Promise<ScheduledPlayReport> {
  const t = now();
  const { results } = await env.DB.prepare(
    `SELECT a.id, a.course_id, a.scheduled_open_at, a.scheduled_close_at, c.deleted_at AS course_deleted_at, c.archived_at AS course_archived_at
       FROM activities a JOIN courses c ON c.id = a.course_id
      WHERE a.status = 'scheduled' AND a.scheduled_open_at <= ? AND a.deleted_at IS NULL
      ORDER BY a.scheduled_open_at LIMIT ?`,
  )
    .bind(t, POLICY.CRON_BATCH_LIMIT + 1)
    .all<DueRow>();
  const batch = results.slice(0, POLICY.CRON_BATCH_LIMIT);
  const report: ScheduledPlayReport = {
    due: batch.length,
    opened: 0,
    retry: 0,
    missed: 0,
    failed: 0,
    backlog: results.length > batch.length,
  };

  const toReady = (id: string) =>
    env.DB.prepare(
      `UPDATE activities SET status = 'ready', scheduled_open_at = NULL, scheduled_close_at = NULL, status_changed_at = ?1, updated_at = ?1
        WHERE id = ?2 AND status = 'scheduled'`,
    )
      .bind(now(), id)
      .run();

  for (const r of batch) {
    const deadline = r.scheduled_close_at ?? r.scheduled_open_at + GRACE_MS;
    if (r.course_deleted_at !== null || r.course_archived_at !== null || t >= deadline) {
      await toReady(r.id);
      report.missed++;
      console.warn(JSON.stringify({ level: 'warn', msg: 'activity.schedule_missed', activity_id: r.id, course_id: r.course_id }));
      continue;
    }
    // Claim: only the run that flips scheduled → ready may open it.
    const claim = await env.DB.prepare(
      `UPDATE activities SET status = 'ready', status_changed_at = ?1 WHERE id = ?2 AND status = 'scheduled'`,
    )
      .bind(now(), r.id)
      .run();
    if (claim.meta.changes !== 1) continue;
    try {
      const remainingSec = r.scheduled_close_at === null ? undefined : Math.max(1, Math.floor((r.scheduled_close_at - now()) / 1000));
      await openActivity(env, r.id, remainingSec === undefined ? {} : { duration_sec: remainingSec });
      await env.DB.prepare(
        `UPDATE activities SET scheduled_open_at = NULL, scheduled_close_at = NULL WHERE id = ? AND status <> 'scheduled'`,
      )
        .bind(r.id)
        .run();
      report.opened++;
    } catch (e) {
      // Not opened: restore the schedule so the next minute retries within the window.
      await env.DB.prepare(`UPDATE activities SET status = 'scheduled', status_changed_at = ?1 WHERE id = ?2 AND status = 'ready'`)
        .bind(now(), r.id)
        .run();
      const code = isAppError(e) ? e.code : String(e);
      if (isAppError(e) && (e.code === 'live.errSettling' || e.code === 'live.errNotOpenable')) report.retry++;
      else report.failed++;
      console.error(
        JSON.stringify({ level: 'error', msg: 'activity.schedule_open_failed', activity_id: r.id, course_id: r.course_id, err: code }),
      );
    }
  }
  return report;
}
