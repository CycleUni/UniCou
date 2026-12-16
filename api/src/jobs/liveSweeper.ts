/**
 * Live sweeper (JobAlarm, SDD §10.3.6). Finds live units whose D1 state says they should have
 * moved on and asks their course DO to re-evaluate via settle(). It NEVER writes unit status itself:
 * the DO is the only owner of `open`…`closed` transitions. It runs when the JobAlarm finds it due (jobs/nextDue.ts).
 */
import { and, eq, exists, inArray, isNotNull, isNull, lt, or, sql } from 'drizzle-orm';
import { union } from 'drizzle-orm/sqlite-core';
import { z } from 'zod';
import { activities, attendanceSessions, courses, createDb } from '../db';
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

/**
 * What CourseLive.settle() returns. The RPC stub does not show the payload's type, and a refusal carries no `value`,
 * so it is parsed rather than asserted.
 */
const settleResult = z.object({
  ok: z.boolean(),
  value: z.object({ units: z.array(z.object({ unit_id: z.string(), phase: z.string(), hard_close_at: z.number() })) }).optional(),
});

export async function liveSweeper(env: Env): Promise<SweepReport> {
  const t = now();
  const stuckBefore = t - POLICY.LIVE_SWEEP_STUCK_AFTER;
  const overdueBefore = t - POLICY.LIVE_SUBMIT_GRACE_MS - POLICY.LIVE_SWEEP_STUCK_AFTER;
  const db = createDb(env.UNICOU_DB);
  const settling = ['closing', 'flushing', 'flush_failed'] as const;
  const att = attendanceSessions;
  const act = activities;
  const attKind = sql<'attendance' | 'activity'>`'attendance'`.as('kind');
  const actKind = sql<'attendance' | 'activity'>`'activity'`.as('kind');
  const results = await union(
    db
      .select({ id: att.id, course_id: att.courseId, kind: attKind })
      .from(att)
      .where(and(inArray(att.status, settling), lt(att.statusChangedAt, stuckBefore))),
    db
      .select({ id: att.id, course_id: att.courseId, kind: attKind })
      .from(att)
      .where(and(eq(att.status, 'open'), lt(att.closesAt, overdueBefore))),
    db
      .select({ id: act.id, course_id: act.courseId, kind: actKind })
      .from(act)
      .where(and(inArray(act.status, settling), lt(act.statusChangedAt, stuckBefore))),
    db
      .select({ id: act.id, course_id: act.courseId, kind: actKind })
      .from(act)
      .where(
        and(
          eq(act.status, 'open'),
          or(
            lt(act.hardCloseAt, t),
            // T-EXAM-14: past the class deadline is normal while extended / make-up students write (hard_close_at covers them).
            and(lt(act.endsAt, overdueBefore), isNull(act.generalEndedAt), isNull(act.makeupBaseJson)),
          ),
        ),
      ),
  ).limit(POLICY.CRON_BATCH_LIMIT + 1);
  const batch = results.slice(0, POLICY.CRON_BATCH_LIMIT);
  let settled = 0;
  let failed = 0;
  for (const r of batch) {
    try {
      const parsed = settleResult.safeParse(await liveStub(env, r.course_id).settle({ courseId: r.course_id, unitId: r.id, kind: r.kind }));
      // `ok` is false only for domain refusals (e.g. not found); an unreadable result counts as one.
      if (parsed.success && parsed.data.ok) settled++;
      else failed++;
      // Still open because someone kept using it: D1's idle deadline was stale (the DO moves it without
      // writing D1). Copy the DO's so the next sweeps leave the unit alone until then.
      if (r.kind === 'activity') {
        const units = parsed.success ? (parsed.data.value?.units ?? []) : [];
        const live = units.find((u) => u.unit_id === r.id);
        if (live?.phase === 'open' && live.hard_close_at > t) {
          await db
            .update(act)
            .set({ hardCloseAt: live.hard_close_at })
            .where(and(eq(act.id, r.id), eq(act.status, 'open'), lt(act.hardCloseAt, live.hard_close_at)));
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
  const db = createDb(env.UNICOU_DB);
  const results = await db
    .selectDistinct({ id: courses.id, deleted_at: courses.deletedAt })
    .from(courses)
    .where(
      and(
        or(isNotNull(courses.deletedAt), isNotNull(courses.archivedAt)),
        or(
          exists(
            db
              .select({ x: sql`1` })
              .from(activities)
              .where(and(eq(activities.courseId, courses.id), eq(activities.status, 'open'))),
          ),
          exists(
            db
              .select({ x: sql`1` })
              .from(attendanceSessions)
              .where(and(eq(attendanceSessions.courseId, courses.id), eq(attendanceSessions.status, 'open'))),
          ),
        ),
      ),
    )
    .limit(POLICY.LIVE_TEARDOWN_RETRY_LIMIT);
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
