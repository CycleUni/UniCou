/**
 * Live sweeper (cron `* * * * *`, SDD §10.3.6). Finds live units whose D1 state says they should have
 * moved on and asks their course DO to re-evaluate via settle(). It NEVER writes unit status itself:
 * the DO is the only owner of `open`…`closed` transitions.
 */
import type { Env } from '../env';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
import { teardownCourseLive } from '../services/courses/lifecycle';
import { liveStub } from '../services/live/liveClient';

export interface SweepReport {
  examined: number;
  settled: number;
  failed: number;
  backlog: boolean;
  /** Deleted courses whose live units were (re)torn down (T-CRS-05 retry). */
  tornDown: number;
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
      // Still open because someone kept using it: D1's idle deadline was stale (the DO moves it without
      // writing D1). Copy the DO's so the next sweeps leave the unit alone until then.
      if (r.kind === 'activity') {
        // A refusal carries no value (the typed stub does not show it).
        const units = (res as { value?: { units: { unit_id: string; phase: string; hard_close_at: number }[] } }).value?.units ?? [];
        const live = units.find((u) => u.unit_id === r.id);
        if (live?.phase === 'open' && live.hard_close_at > t) {
          await env.DB.prepare(`UPDATE activities SET hard_close_at = ? WHERE id = ? AND status = 'open' AND hard_close_at < ?`)
            .bind(live.hard_close_at, r.id, live.hard_close_at)
            .run();
        }
      }
    } catch (e) {
      failed++;
      console.error(JSON.stringify({ level: 'error', msg: 'live.sweep_failed', unit: r.id, course_id: r.course_id, err: String(e) }));
    }
  }
  const tornDown = await retryTeardowns(env);
  return { examined: batch.length, settled, failed, backlog: results.length > POLICY.CRON_BATCH_LIMIT, tornDown };
}

/** A deleted or archived (SDD §22.11) course must not keep open units (its teardown RPC may have failed): tear down again. */
async function retryTeardowns(env: Env): Promise<number> {
  const { results } = await env.DB.prepare(
    `SELECT DISTINCT c.id, c.deleted_at FROM courses c
      WHERE (c.deleted_at IS NOT NULL OR c.archived_at IS NOT NULL)
        AND (EXISTS (SELECT 1 FROM activities a WHERE a.course_id = c.id AND a.status = 'open')
          OR EXISTS (SELECT 1 FROM attendance_sessions s WHERE s.course_id = c.id AND s.status = 'open'))
      LIMIT 20`,
  ).all<{ id: string; deleted_at: number | null }>();
  let n = 0;
  for (const r of results) {
    try {
      await teardownCourseLive(env, r.id, r.deleted_at !== null ? 'delete' : 'archive');
      n++;
    } catch (e) {
      console.error(JSON.stringify({ level: 'error', msg: 'live.teardown_retry_failed', course_id: r.id, err: String(e) }));
    }
  }
  return n;
}
