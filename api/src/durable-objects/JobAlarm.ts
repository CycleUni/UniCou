/**
 * The timer of the time-driven jobs (live-sweeper, scheduled-attendance, scheduled-activities). One instance, driven by
 * its own Durable Object alarm: there is no per-minute cron.
 *
 * The alarm sits at the earliest time any of those jobs could have work (jobs/nextDue.ts). Nothing due, no alarm: an
 * idle day costs 0 requests, 0 rows written and 0 D1 queries. When the alarm fires it asks D1 for the next due time
 * first, and runs the three jobs only when that time has come; then it asks again and re-arms (jobs/index.ts
 * runDueJobs). A run that leaves work behind (a backlog, a sheet waiting its turn) re-arms one minute later; a run
 * that failed re-arms with exponential backoff instead (below), so a long database outage is not retried every minute.
 *
 * Writers that create due work (a schedule, an open unit) call wake(at): the alarm moves earlier, and is written only
 * when it moves. A wake that arrives while a run is in progress is kept in memory and applied when the run re-arms,
 * because the run's next-due query may have been taken before the write the wake reports. That includes a wake that
 * arrives while the re-arm write itself is in flight: the re-arm re-checks for one and applies it before the run is
 * cleared, so no wake is dropped to the hourly reconcile. If the instance dies mid-run the platform retries the
 * alarm, and the retry's queries see that write; the hourly reconcile catches anything else.
 *
 * Failure backoff: after consecutive failed runs the retry delay doubles from one minute to a 30-minute cap
 * (retryDelayMs). The failure count lives in storage, so hibernation or a restart does not restart the sequence;
 * a run without a failure clears it. A wake still moves the alarm earlier than a backoff retry.
 *
 * The platform runs one alarm at a time per object, so the three jobs never overlap with themselves and need no JobLock.
 */
import { DurableObject } from 'cloudflare:workers';
import { withDb } from '../db';
import type { Env } from '../env';
import { runDueJobs, type CronOutcome } from '../jobs';
import { NOTHING_DUE } from '../jobs/nextDue';
import { MINUTE, now } from '../lib/time';

/** Storage key of the consecutive-failed-runs count behind the retry backoff (a number; absent means no failure). */
export const RETRY_BACKOFF_KEY = 'retry-backoff';
/** Retry delay after the first failed run; it doubles per consecutive failure. */
export const RETRY_BACKOFF_BASE_MS = MINUTE;
/** Longest retry delay, however long the failure lasts. */
export const RETRY_BACKOFF_MAX_MS = 30 * MINUTE;

/**
 * How long after a failed run to retry, given how many runs have failed in a row (this one included, so at least 1):
 * 1, 2, 4, 8, 16, then 30 minutes. No jitter: there is one instance, so nothing to spread out.
 */
export function retryDelayMs(failures: number): number {
  const exponent = Math.max(1, Math.floor(failures)) - 1;
  return Math.min(RETRY_BACKOFF_MAX_MS, RETRY_BACKOFF_BASE_MS * 2 ** exponent);
}

const HOURLY_KEY = 'hourly';
interface HourlyPlan {
  next: number;
  /** When work was last reported. */
  dirtyAt: number;
}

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
  /** Serializes alarm reads and writes outside a run, so a later alarm never overwrites an earlier one. */
  private alarmTail: Promise<void> = Promise.resolve();

  /** Something may be due at `at` (usually "now"). Writes only when it moves the alarm earlier. */
  async wake(at: number, t: number = now()): Promise<void> {
    if (at >= NOTHING_DUE) return;
    if (this.handToRun(at, t)) return;
    await this.withAlarmLock(async () => {
      // A run may have started while this wake waited for the lock or read the alarm: hand the wake to that run
      // instead of writing over its re-arm from a stale read. Each check reads `current` fresh (handToRun): a run
      // starts during an await, which control-flow narrowing cannot see, so it would call the second check dead.
      if (this.handToRun(at, t)) return;
      const set = await this.ctx.storage.getAlarm();
      if (this.handToRun(at, t)) return;
      if (set !== null && set <= at) return;
      await this.ctx.storage.setAlarm(at);
    });
  }

  /** Hand a wake to the run in progress, if any, for its re-arm. Returns whether a run took it. */
  private handToRun(at: number, t: number): boolean {
    if (!this.current) return false;
    this.notePending(at, t);
    return true;
  }

  /** Keep a wake that arrived during a run for its re-arm: the earliest time, and when the last such wake arrived. */
  private notePending(at: number, t: number): void {
    if (!this.current) return;
    this.current.pending = { at: Math.min(at, this.current.pending?.at ?? Infinity), receivedAt: t };
  }

  private async withAlarmLock<T>(fn: () => Promise<T>): Promise<T> {
    let release: () => void = () => undefined;
    const mine = new Promise<void>((resolve) => {
      release = resolve;
    });
    const prev = this.alarmTail;
    this.alarmTail = prev.then(() => mine);
    await prev;
    try {
      return await fn();
    } finally {
      release();
    }
  }

  override async alarm(): Promise<void> {
    await this.runNow();
  }

  /** One run, as the alarm does it (tests call it directly). Returns what ran and the time it re-armed to (null: none). */
  async runNow(): Promise<{ outcome: CronOutcome; next: number | null }> {
    // Its own database scope, like every CourseLive entry point: an alarm is its own I/O context, so it may not reuse a
    // client opened by a Worker request, a test, or another Durable Object. Without this the run fell back to the
    // module-level unscoped client (src/db/index.ts), whose socket belongs to whichever context opened it first;
    // the next query from a different context then fails with "Cannot perform I/O on behalf of a different
    // Durable Object". The jobs' queries are this run's, opened here and closed when it ends.
    return withDb(this.ctx, () => this.run());
  }

  private async run(): Promise<{ outcome: CronOutcome; next: number | null }> {
    const run: Run = { pending: null };
    this.current = run;
    try {
      const { outcome, next, queriedAt, failed } = await runDueJobs(this.env);
      // A wake that arrives during the backoff bookkeeping lands in run.pending and is applied right after.
      const base = await this.applyBackoff(next, queriedAt, failed);
      const armed = await this.withAlarmLock(async () => {
        let target = rearmAt(base, run.pending, queriedAt);
        for (;;) {
          const seen = run.pending;
          const result = await this.writeAlarm(target);
          // A wake that arrived during that write replaced run.pending. Re-apply it instead of dropping it: loop
          // until a write completes with no wake in between. The exits below clear `current` in the same
          // synchronous step as this check, so a wake either is seen here or arrives after the clear and takes
          // the normal wake path (queued on the alarm lock, then reading the alarm this run just set).
          if (run.pending === seen) {
            this.clearRun(run);
            return result;
          }
          const candidate = rearmAt(target, run.pending, queriedAt);
          // The wake does not move the alarm earlier than where it already sits: it is covered, no second write.
          if (candidate === target) {
            this.clearRun(run);
            return result;
          }
          target = candidate;
        }
      });
      return { outcome, next: armed };
    } finally {
      this.clearRun(run);
    }
  }

  /**
   * Write one re-arm target to storage; returns the alarm left armed (null: none). Its own method so a test
   * can patch it on the instance to land a wake while the write is in flight — patching the storage object's
   * methods does not reach this code, because each `ctx.storage` access may hand out a fresh wrapper.
   */
  private async writeAlarm(target: number): Promise<number | null> {
    if (target >= NOTHING_DUE) {
      // Inside the handler the alarm that fired is already gone; a direct call (a test) may still find one.
      if ((await this.ctx.storage.getAlarm()) !== null) await this.ctx.storage.deleteAlarm();
      return null;
    }
    await this.ctx.storage.setAlarm(target);
    return target;
  }

  private clearRun(run: Run): void {
    if (this.current === run) this.current = null;
  }

  /**
   * Where a run re-arms before pending wakes are considered. A failed run's `next` is a one-minute placeholder: the
   * stored failure count stretches it to the backoff delay. A run without a failure clears the count (only writing
   * when there is one to clear). A storage failure here must not lose the re-arm, so it only degrades the backoff.
   */
  private async applyBackoff(next: number, queriedAt: number, failed: boolean): Promise<number> {
    let stored = 0;
    try {
      const value = await this.ctx.storage.get<number>(RETRY_BACKOFF_KEY);
      if (typeof value === 'number' && Number.isFinite(value) && value > 0) stored = Math.floor(value);
      if (!failed) {
        if (value !== undefined) await this.ctx.storage.delete(RETRY_BACKOFF_KEY);
        return next;
      }
      const failures = stored + 1;
      await this.ctx.storage.put(RETRY_BACKOFF_KEY, failures);
      return Math.max(next, queriedAt + retryDelayMs(failures));
    } catch (e) {
      console.error(JSON.stringify({ level: 'error', msg: 'jobs.retry_backoff_storage_failed', err: String(e) }));
      return failed ? Math.max(next, queriedAt + retryDelayMs(stored + 1)) : next;
    }
  }

  /** When the hourly cron next has something to do (jobs/hourly.ts); 0 = the next hour. */
  async hourlyAt(): Promise<number> {
    return (await this.ctx.storage.get<HourlyPlan>(HOURLY_KEY))?.next ?? 0;
  }

  /** A write made work for the hourly jobs. */
  async hourlyWork(t: number): Promise<void> {
    await this.ctx.storage.put<HourlyPlan>(HOURLY_KEY, { next: 0, dirtyAt: t });
  }

  /** What a run that began at `began` found; work reported since then may be newer than what it read, so that stays. */
  async planHourly(next: number, began: number): Promise<void> {
    const dirtyAt = (await this.ctx.storage.get<HourlyPlan>(HOURLY_KEY))?.dirtyAt ?? 0;
    await this.ctx.storage.put<HourlyPlan>(HOURLY_KEY, { next: dirtyAt >= began ? 0 : next, dirtyAt });
  }

  async alarmAt(): Promise<number | null> {
    return this.ctx.storage.getAlarm();
  }
}
