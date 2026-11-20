/**
 * Live sweeper (cron `* * * * *`, SDD §10.3.6). Finds live units whose D1 state says they should have
 * moved on and asks their course DO to re-evaluate via settle(). It NEVER writes unit status itself:
 * the DO is the only owner of `open`…`closed` transitions.
 */
import type { Env } from '../env';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
import { liveStub } from '../services/live/liveClient';

export interface SweepReport {
  examined: number;
  settled: number;
  failed: number;
  backlog: boolean;
}

export async function liveSweeper(env: Env): Promise<SweepReport> {
  const t = now();
  const stuckBefore = t - POLICY.LIVE_SWEEP_STUCK_AFTER;
  const overdueBefore = t - POLICY.LIVE_SUBMIT_GRACE_MS - POLICY.LIVE_SWEEP_STUCK_AFTER;
  const { results } = await env.DB.prepare(
    `SELECT id, course_id, 'attendance' AS kind FROM attendance_sessions WHERE status IN ('closing', 'flushing', 'flush_failed') AND status_changed_at < ?1
     UNION SELECT id, course_id, 'attendance' FROM attendance_sessions WHERE status = 'open' AND closes_at < ?2
     UNION SELECT id, course_id, 'activity' FROM activities WHERE status IN ('closing', 'flushing', 'flush_failed') AND status_changed_at < ?1
     UNION SELECT id, course_id, 'activity' FROM activities WHERE status = 'open' AND (hard_close_at < ?4 OR ends_at < ?2)
     LIMIT ?3`,
  )
    .bind(stuckBefore, overdueBefore, POLICY.CRON_BATCH_LIMIT + 1, t)
    .all<{ id: string; course_id: string; kind: 'attendance' | 'activity' }>();
  const batch = results.slice(0, POLICY.CRON_BATCH_LIMIT);
  let settled = 0;
  let failed = 0;
  for (const r of batch) {
    try {
      const res = await liveStub(env, r.course_id).settle({ courseId: r.course_id, unitId: r.id, kind: r.kind });
      // RPC results are plain data; `ok` is false only for domain refusals (e.g. not found).
      if ((res as { ok: boolean }).ok) settled++;
      else failed++;
    } catch (e) {
      failed++;
      console.error(JSON.stringify({ level: 'error', msg: 'live.sweep_failed', unit: r.id, course_id: r.course_id, err: String(e) }));
    }
  }
  return { examined: batch.length, settled, failed, backlog: results.length > POLICY.CRON_BATCH_LIMIT };
}
