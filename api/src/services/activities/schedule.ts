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
import { activityRowCols, examSettingsOfRow, found, getActivityRow, itemsAsInput, readinessErrors, type FullActivity } from './activities';
import { notifyCourseStudents } from '../notify/inbox';

export interface ScheduleView {
  activity_id: string;
  status: 'scheduled' | 'ready';
  scheduled_open_at: number | null;
  scheduled_close_at: number | null;
}

export async function scheduleActivity(
  env: Env,
  a: FullActivity,
  input: { open_at: number; close_at?: number | null | undefined },
): Promise<ScheduleView> {
  const r = a.row;
  const { id } = r;
  if (r.status !== 'ready' && r.status !== 'scheduled') throw new AppError('live.errNotSchedulable');
  const t = now();
  const closeAt = input.close_at ?? null;
  if (input.open_at <= t) throw new AppError('common.errValidation', { extra: { fields: { open_at: 'live.validation.openAtPast' } } });
  if (closeAt !== null && (closeAt <= input.open_at || closeAt - input.open_at > POLICY.LIVE_DURATION_MAX))
    throw new AppError('common.errValidation', { extra: { fields: { close_at: 'live.validation.closeAtRange' } } });
  // SDD §22.94: a class end that is over when the exam opens could never be played.
  const exam = examSettingsOfRow(r);
  if (exam?.latest_end_at != null && exam.latest_end_at <= input.open_at)
    throw new AppError('common.errValidation', { extra: { fields: { latest_end_at: 'exam.validation.latestEndAt' } } });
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

export async function unscheduleActivity(env: Env, a: FullActivity): Promise<ScheduleView> {
  const { id } = a.row;
  if (a.row.status === 'ready') return { activity_id: id, status: 'ready', scheduled_open_at: null, scheduled_close_at: null };
  if (a.row.status !== 'scheduled') throw new AppError('live.errNotSchedulable');
  const t = now();
  const [written] = await createDb(env.UNICOU_DB)
    .update(activities)
    .set({ status: 'ready', scheduledOpenAt: null, scheduledCloseAt: null, statusChangedAt: t, updatedAt: t })
    .where(and(eq(activities.id, id), eq(activities.status, 'scheduled'), isNull(activities.deletedAt)))
    .returning(activityRowCols);
  // Nothing written: somebody else moved it. Another cancel leaves it as asked; the cron has it playing already.
  const fresh = written ?? found(await getActivityRow(env, id));
  if (fresh.status !== 'ready') throw new AppError('live.errNotSchedulable');
  await notifyExamRow(env, fresh);
  return { activity_id: id, status: 'ready', scheduled_open_at: null, scheduled_close_at: null };
}
