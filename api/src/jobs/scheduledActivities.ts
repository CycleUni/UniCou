/**
 * Scheduled activity play (cron `* * * * *`, T-LIVE-14, SDD §10.3). Due `scheduled` activities are claimed with a
 * conditional `scheduled → ready` UPDATE (so a concurrent cancel or a second cron run cannot double-open) and then
 * played through openActivity() — the manual path. The countdown starts at the real open, and `scheduled_close_at`
 * becomes the remaining duration. A failed open puts the activity back to `scheduled` and is retried next minute until
 * its window has passed (or, with no close time, POLICY.ACTIVITY_SCHEDULE_GRACE_MS after the open time), then it is `ready` again. A run that dies between the claim and the
 * open leaves `ready` with the schedule still set: the next run puts such a stale claim back to `scheduled` first.
 */
import { and, asc, eq, isNotNull, isNull, lt, lte, ne } from 'drizzle-orm';
import { activities, courses, createDb } from '../db';
import type { Env } from '../env';
import { isAppError } from '../lib/errors';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
import { openActivity } from '../services/activities/live';
import { scheduledMakeups } from '../services/exams/windows';

export interface ScheduledPlayReport {
  due: number;
  opened: number;
  retry: number;
  missed: number;
  failed: number;
  backlog: boolean;
  /** T-EXAM-14: exams whose make-up period began and that this run opened (restricted reopen). */
  makeups: number;
  /** Claims left behind by a crashed run (ready, schedule still set) that went back to `scheduled`. */
  reclaimed: number;
}

interface DueRow {
  id: string;
  course_id: string;
  scheduled_open_at: number;
  scheduled_close_at: number | null;
  course_deleted_at: number | null;
  course_archived_at: number | null;
}

export async function scheduledActivityPlay(env: Env): Promise<ScheduledPlayReport> {
  const db = createDb(env.UNICOU_DB);
  const a = activities;
  // A claim flips scheduled → ready and keeps scheduled_open_at; every other way out of `scheduled` clears it (cancel, missed,
  // opened). So `ready` with a schedule still set, for longer than any live claim takes, is a run that died before openActivity.
  // Back to `scheduled`, the loop below opens it (still inside its window) or gives it up as missed; an open that did
  // complete is no longer `ready`, so this never reopens anything.
  const reclaimed = await db
    .update(a)
    .set({ status: 'scheduled', statusChangedAt: now() })
    .where(
      and(
        eq(a.status, 'ready'),
        isNotNull(a.scheduledOpenAt),
        isNull(a.deletedAt),
        lt(a.statusChangedAt, now() - POLICY.ACTIVITY_SCHEDULE_CLAIM_STALE),
      ),
    )
    .run();
  if (reclaimed.meta.changes > 0) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'activity.schedule_reclaimed', count: reclaimed.meta.changes }));
  }
  const t = now();
  const results = (await db
    .select({
      id: a.id,
      course_id: a.courseId,
      scheduled_open_at: a.scheduledOpenAt,
      scheduled_close_at: a.scheduledCloseAt,
      course_deleted_at: courses.deletedAt,
      course_archived_at: courses.archivedAt,
    })
    .from(a)
    .innerJoin(courses, eq(courses.id, a.courseId))
    .where(and(eq(a.status, 'scheduled'), lte(a.scheduledOpenAt, t), isNull(a.deletedAt)))
    .orderBy(asc(a.scheduledOpenAt))
    .limit(POLICY.CRON_BATCH_LIMIT + 1)) as DueRow[]; // scheduled_open_at <= t is never NULL
  const batch = results.slice(0, POLICY.CRON_BATCH_LIMIT);
  const report: ScheduledPlayReport = {
    due: batch.length,
    opened: 0,
    retry: 0,
    missed: 0,
    failed: 0,
    backlog: results.length > batch.length,
    makeups: 0,
    reclaimed: reclaimed.meta.changes,
  };

  const toReady = (id: string) => {
    const at = now();
    return db
      .update(a)
      .set({ status: 'ready', scheduledOpenAt: null, scheduledCloseAt: null, statusChangedAt: at, updatedAt: at })
      .where(and(eq(a.id, id), eq(a.status, 'scheduled')))
      .run();
  };

  for (const r of batch) {
    const deadline = r.scheduled_close_at ?? r.scheduled_open_at + POLICY.ACTIVITY_SCHEDULE_GRACE_MS;
    if (r.course_deleted_at !== null || r.course_archived_at !== null || t >= deadline) {
      await toReady(r.id);
      report.missed++;
      console.warn(JSON.stringify({ level: 'warn', msg: 'activity.schedule_missed', activity_id: r.id, course_id: r.course_id }));
      continue;
    }
    // Claim: only the run that flips scheduled → ready may open it.
    const claim = await db
      .update(a)
      .set({ status: 'ready', statusChangedAt: now() })
      .where(and(eq(a.id, r.id), eq(a.status, 'scheduled')))
      .run();
    if (claim.meta.changes !== 1) continue;
    try {
      const remainingSec = r.scheduled_close_at === null ? undefined : Math.max(1, Math.floor((r.scheduled_close_at - now()) / 1000));
      await openActivity(env, r.id, remainingSec === undefined ? {} : { duration_sec: remainingSec });
      await db
        .update(a)
        .set({ scheduledOpenAt: null, scheduledCloseAt: null })
        .where(and(eq(a.id, r.id), ne(a.status, 'scheduled')));
      report.opened++;
    } catch (e) {
      // Not opened: restore the schedule so the next minute retries within the window.
      await db
        .update(a)
        .set({ status: 'scheduled', statusChangedAt: now() })
        .where(and(eq(a.id, r.id), eq(a.status, 'ready')));
      const code = isAppError(e) ? e.code : String(e);
      if (isAppError(e) && (e.code === 'live.errSettling' || e.code === 'live.errNotOpenable')) report.retry++;
      else report.failed++;
      console.error(
        JSON.stringify({ level: 'error', msg: 'activity.schedule_open_failed', activity_id: r.id, course_id: r.course_id, err: code }),
      );
    }
  }
  // T-EXAM-14 (SDD §22.32.3 關閉觸發): make-up starts belong to this per-minute job; their ends to the DO alarm.
  report.makeups = (await scheduledMakeups(env)).opened;
  return report;
}
