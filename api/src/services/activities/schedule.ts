/**
 * Scheduled play (T-LIVE-14; SDD §10.3). A `ready` activity gets `scheduled_open_at` (and optionally
 * `scheduled_close_at`) and moves to `scheduled`; the per-minute cron (jobs/scheduledActivities.ts) opens it
 * through openActivity() exactly like a manual play. Cancelling returns it to `ready`. Both transitions are
 * conditional UPDATEs, so a cron open racing a cancel resolves to whichever statement wins.
 */
import { notifyExamRow } from '../exams/liveExams';
import { assertOrderingEnabled } from './ordering';
import { and, eq, inArray, isNull } from 'drizzle-orm';
import { activities, createDb, writtenRows } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { itemsAsInput, loadActivity, readinessErrors } from './activities';
import { notifyCourseStudents } from '../notify/inbox';

export interface ScheduleView {
  activity_id: string;
  status: 'scheduled' | 'ready';
  scheduled_open_at: number | null;
  scheduled_close_at: number | null;
}

export async function scheduleActivity(
  env: Env,
  id: string,
  input: { open_at: number; close_at?: number | null | undefined },
): Promise<ScheduleView> {
  const a = await loadActivity(env, id);
  const r = a.row;
  if (r.status !== 'ready' && r.status !== 'scheduled') throw new AppError('live.errNotSchedulable');
  const t = now();
  const closeAt = input.close_at ?? null;
  if (input.open_at <= t) throw new AppError('common.errValidation', { extra: { fields: { open_at: 'live.validation.openAtPast' } } });
  if (closeAt !== null && (closeAt <= input.open_at || closeAt - input.open_at > POLICY.LIVE_DURATION_MAX))
    throw new AppError('common.errValidation', { extra: { fields: { close_at: 'live.validation.closeAtRange' } } });
  const errs = readinessErrors(itemsAsInput(a), {
    promptOptional: r.kind === 'quick',
    exam: r.kind === 'exam',
    anonymous: r.anonymous === 1,
    stored: true,
  });
  if (errs) throw new AppError('common.errValidation', { extra: { fields: errs } });
  assertOrderingEnabled(env, a.items);
  const res = await createDb(env.UNICOU_DB)
    .update(activities)
    .set({ status: 'scheduled', scheduledOpenAt: input.open_at, scheduledCloseAt: closeAt, statusChangedAt: t, updatedAt: t })
    .where(and(eq(activities.id, id), inArray(activities.status, ['ready', 'scheduled']), isNull(activities.deletedAt)));
  if (writtenRows(res) !== 1) throw new AppError('live.errNotSchedulable');
  // Notification center: rescheduling an exam students already knew about is a time change. The first
  // scheduling is announced by the exam_open notification when it opens.
  if (r.kind === 'exam' && r.status === 'scheduled' && (r.scheduled_open_at !== input.open_at || r.scheduled_close_at !== closeAt))
    await notifyCourseStudents(env, r.course_id, {
      kind: 'exam_time_changed',
      refId: id,
      text: { template: 'exam_time_changed', name: r.title },
      dedupeKey: `exam_time_changed:schedule:${id}:${input.open_at}:${closeAt ?? 'none'}`,
    });
  await notifyExamRow(env, { ...r, status: 'scheduled' });
  return { activity_id: id, status: 'scheduled', scheduled_open_at: input.open_at, scheduled_close_at: closeAt };
}

export async function unscheduleActivity(env: Env, id: string): Promise<ScheduleView> {
  const a = await loadActivity(env, id);
  if (a.row.status === 'ready') return { activity_id: id, status: 'ready', scheduled_open_at: null, scheduled_close_at: null };
  if (a.row.status !== 'scheduled') throw new AppError('live.errNotSchedulable');
  const t = now();
  await createDb(env.UNICOU_DB)
    .update(activities)
    .set({ status: 'ready', scheduledOpenAt: null, scheduledCloseAt: null, statusChangedAt: t, updatedAt: t })
    .where(and(eq(activities.id, id), eq(activities.status, 'scheduled')));
  const fresh = await loadActivity(env, id);
  // Lost the race to the cron: it is already playing; the caller sees the real status.
  if (fresh.row.status !== 'ready') throw new AppError('live.errNotSchedulable');
  await notifyExamRow(env, fresh.row);
  return { activity_id: id, status: 'ready', scheduled_open_at: null, scheduled_close_at: null };
}
