/**
 * The timer of the time-driven jobs (live-sweeper, scheduled-attendance, scheduled-activities). One instance, driven by
 * its own Durable Object alarm: there is no per-minute cron.
 *
 * The alarm sits at the earliest time any of those jobs could have work (jobs/nextDue.ts). Nothing due, no alarm: an
 * idle day costs 0 requests, 0 rows written and 0 D1 queries. When the alarm fires it asks D1 for the next due time
 * first, and runs the three jobs only when that time has come; then it asks again and re-arms (jobs/index.ts
 * runDueJobs). A run that leaves work behind (a backlog, a failure, a sheet waiting its turn) re-arms one minute later.
 *
 * Writers that create due work (a schedule, an open unit) call wake(at): the alarm moves earlier, and is written only
 * when it moves. A wake that arrives while a run is in progress is kept in memory and applied when the run re-arms,
 * because the run's next-due query may have been taken before the write the wake reports. If the instance dies mid-run
 * the platform retries the alarm, and the retry's queries see that write; the hourly reconcile catches anything else.
 *
 * The platform runs one alarm at a time per object, so the three jobs never overlap with themselves and need no JobLock.
 */
import { DurableObject } from 'cloudflare:workers';
import { withDb } from '../db';
import type { Env } from '../env';
import { runDueJobs, type CronOutcome } from '../jobs';
import { NOTHING_DUE } from '../jobs/nextDue';
import { now } from '../lib/time';

export interface Run {
  /** The lowest wake(at) received during this run, and when the last such wake arrived. */
  pending: { at: number; receivedAt: number } | null;
}

/**
 * Where a run re-arms: what it computed, or a wake received during the run if that wake may describe a write the run's
 * last next-due query (taken at `queriedAt`) did not see.
 */
export function rearmAt(next: number, pending: Run['pending'], queriedAt: number): number {
  return pending !== null && pending.receivedAt >= queriedAt ? Math.min(next, pending.at) : next;
}

export class JobAlarm extends DurableObject<Env> {
  private current: Run | null = null;

  /** Something may be due at `at` (usually "now"). Writes only when it moves the alarm earlier. */
  async wake(at: number, t: number = now()): Promise<void> {
    if (at >= NOTHING_DUE) return;
    if (this.current) {
      this.current.pending = { at: Math.min(at, this.current.pending?.at ?? Infinity), receivedAt: t };
      return;
    }
    const set = await this.ctx.storage.getAlarm();
    if (set !== null && set <= at) return;
    await this.ctx.storage.setAlarm(at);
  }

  override async alarm(): Promise<void> {
    await this.runNow();
  }

  /** One run, as the alarm does it (tests call it directly). Returns what ran and the time it re-armed to (null: none). */
  async runNow(): Promise<{ outcome: CronOutcome; next: number | null }> {
    const run: Run = { pending: null };
    this.current = run;
    try {
      // Its own database client, closed when the run ends: an alarm is a request of its own, and a client kept from an earlier
      // alarm (or another object's) belongs to that I/O context, so using it here fails ("Cannot perform I/O on behalf of a
      // different Durable Object").
      const { outcome, next, queriedAt } = await withDb(this.ctx, () => runDueJobs(this.env));
      const at = rearmAt(next, run.pending, queriedAt);
      if (at >= NOTHING_DUE) {
        // Inside the handler the alarm that fired is already gone; a direct call (a test) may still find one.
        if ((await this.ctx.storage.getAlarm()) !== null) await this.ctx.storage.deleteAlarm();
        return { outcome, next: null };
      }
      await this.ctx.storage.setAlarm(at);
      return { outcome, next: at };
    } finally {
      this.current = null;
    }
  }

  async alarmAt(): Promise<number | null> {
    return this.ctx.storage.getAlarm();
  }
}
