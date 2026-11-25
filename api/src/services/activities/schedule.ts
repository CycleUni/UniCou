/**
 * Scheduled play (T-LIVE-14; SDD §10.3). A `ready` activity gets `scheduled_open_at` (and optionally
 * `scheduled_close_at`) and moves to `scheduled`; the per-minute cron (jobs/scheduledActivities.ts) opens it
 * through openActivity() exactly like a manual play. Cancelling returns it to `ready`. Both transitions are
 * conditional UPDATEs, so a cron open racing a cancel resolves to whichever statement wins.
 */
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { itemsAsInput, loadActivity, readinessErrors } from './activities';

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
  const errs = readinessErrors(itemsAsInput(a), { promptOptional: r.kind === 'quick', exam: r.kind === 'exam' });
  if (errs) throw new AppError('common.errValidation', { extra: { fields: errs } });
  const res = await env.DB.prepare(
    `UPDATE activities SET status = 'scheduled', scheduled_open_at = ?1, scheduled_close_at = ?2, status_changed_at = ?3, updated_at = ?3
      WHERE id = ?4 AND status IN ('ready', 'scheduled') AND deleted_at IS NULL`,
  )
    .bind(input.open_at, closeAt, t, id)
    .run();
  if (res.meta.changes !== 1) throw new AppError('live.errNotSchedulable');
  return { activity_id: id, status: 'scheduled', scheduled_open_at: input.open_at, scheduled_close_at: closeAt };
}

export async function unscheduleActivity(env: Env, id: string): Promise<ScheduleView> {
  const a = await loadActivity(env, id);
  if (a.row.status === 'ready') return { activity_id: id, status: 'ready', scheduled_open_at: null, scheduled_close_at: null };
  if (a.row.status !== 'scheduled') throw new AppError('live.errNotSchedulable');
  const t = now();
  await env.DB.prepare(
    `UPDATE activities SET status = 'ready', scheduled_open_at = NULL, scheduled_close_at = NULL, status_changed_at = ?1, updated_at = ?1
      WHERE id = ?2 AND status = 'scheduled'`,
  )
    .bind(t, id)
    .run();
  const fresh = await loadActivity(env, id);
  // Lost the race to the cron: it is already playing; the caller sees the real status.
  if (fresh.row.status !== 'ready') throw new AppError('live.errNotSchedulable');
  return { activity_id: id, status: 'ready', scheduled_open_at: null, scheduled_close_at: null };
}
