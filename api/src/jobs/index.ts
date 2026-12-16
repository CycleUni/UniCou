/**
 * Cron dispatch (SDD §4.2). Every cron job runs under runAlone(<job name>) so overlapping invocations
 * (slow previous run, duplicate trigger) never execute the same job concurrently.
 *
 * The time-driven jobs (DUE_JOBS: live sweeper, scheduled attendance, scheduled play) have no cron: the JobAlarm DO's
 * alarm runs them when something is due (durable-objects/JobAlarm.ts). Cron keeps what is calendar-driven or a safety
 * net: cleanup, the hourly syncs and reminders, the daily checks, and the hourly reconcile of that alarm.
 */
import type { Env } from '../env';
import { jobAlarmStub, quietEnv } from '../lib/jobAlarm';
import { runAlone } from '../lib/jobLock';
import { POLICY } from '../lib/policy';
import { MINUTE, now } from '../lib/time';
import { cleanup } from './cleanup';
import { consistencyCheck } from './consistency';
import { archiveEndedTerms, archiveEndedTermsWithDueWork } from '../services/courses/lifecycle';
import { learningAlerts } from './learningAlerts';
import { liveSweeper } from './liveSweeper';
import { nextDueAt } from './nextDue';
import { scheduledActivityPlay } from './scheduledActivities';
import { scheduledAttendanceOpen } from './scheduledAttendance';
import { studyRemindersJob } from './studyReminders';
import { rosterSourceJob } from '../services/schools/rosterSource';
import { syncSchoolRegistry } from '../services/schools/registry';
import { uniauthEnabled } from '../services/accounts/uniauth';

export interface Job {
  name: string;
  run: (env: Env) => Promise<unknown>;
  /** Lock lease (runAlone default: 5 min). Long jobs ask for more so the lease cannot lapse mid-run and let a second run overlap. */
  ttlMs?: number;
}

/** The jobs the JobAlarm runs when something is due (no cron of their own). */
export const DUE_JOBS: Job[] = [
  { name: 'live-sweeper', run: liveSweeper },
  { name: 'scheduled-attendance', run: scheduledAttendanceOpen },
  { name: 'scheduled-activities', run: scheduledActivityPlay },
];

export const CRON_JOBS: Record<string, Job[]> = {
  '17 * * * *': [
    // The JobAlarm's safety net: a wake that never arrived delays a scheduled open by at most this hour.
    { name: 'job-alarm-reconcile', run: reconcileJobAlarm, ttlMs: POLICY.HOURLY_JOB_LOCK_TTL },
    { name: 'cleanup', run: cleanup, ttlMs: POLICY.HOURLY_JOB_LOCK_TTL },
    // The students who chose this hour for their daily study reminder (SDD §22.52).
    { name: 'study-reminders', run: studyRemindersJob, ttlMs: POLICY.HOURLY_JOB_LOCK_TTL },
    // School enrolment APIs (SDD §22.20): daily per school, resuming a paged sync every hour until it is done.
    { name: 'roster-sources', run: rosterSourceJob, ttlMs: POLICY.HOURLY_JOB_LOCK_TTL },
    // AUTH_BACKEND=uniauth (SDD §22.42): the shared school registry; `school.changed` does it at once, this catches up.
    {
      name: 'school-registry',
      run: (env) => (uniauthEnabled(env) ? syncSchoolRegistry(env) : Promise.resolve(null)),
      ttlMs: POLICY.HOURLY_JOB_LOCK_TTL,
    },
  ],
  // Daily at 03:00 Taipei; with it the archive of courses whose term has ended (SDD §22.62).
  '0 19 * * *': [
    { name: 'consistency', run: consistencyCheck },
    { name: 'term-archive', run: (env) => archiveEndedTerms(env, now()) },
  ],
  // Daily at 07:00 Taipei: learning alerts, so the staff's push arrives in the morning (SDD §22.23).
  '0 23 * * *': [{ name: 'learning-alerts', run: learningAlerts }],
};

export type CronOutcome = { name: string; ran: boolean }[];

export async function runCron(cron: string, env: Env): Promise<CronOutcome> {
  const jobs = CRON_JOBS[cron];
  if (jobs === undefined) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'unknown cron', cron }));
    return [];
  }
  return runJobs(cron, env, jobs, 'locked');
}

export interface DueRun {
  outcome: CronOutcome;
  /** When to look again (NOTHING_DUE: never, until a wake). */
  next: number;
  /** When the last next-due query was taken: a wake received from then on may describe a write it did not see. */
  queriedAt: number;
}

/**
 * One JobAlarm run. Asks D1 when work is next due; runs the three jobs only when that time has come, then asks again. A
 * run that left work behind, or a query that failed, looks again in a minute (the old cron cadence).
 */
export async function runDueJobs(env: Env): Promise<DueRun> {
  const t = now();
  let due = t;
  try {
    due = await nextDueAt(env, t);
  } catch (e) {
    // Cannot tell: run, as the cron did.
    console.error(JSON.stringify({ level: 'error', msg: 'jobs.next_due_failed', err: String(e) }));
  }
  if (due > t) return { outcome: DUE_JOBS.map((j) => ({ name: j.name, ran: false })), next: due, queriedAt: t };
  // A course whose term is over is archived first (SDD §22.62), so the jobs give up its scheduled work.
  try {
    const archived = await archiveEndedTermsWithDueWork(quietEnv(env), t);
    if (archived > 0) console.log(JSON.stringify({ level: 'info', msg: 'jobs.term_ended_archived', courses: archived }));
  } catch (e) {
    console.error(JSON.stringify({ level: 'error', msg: 'jobs.term_end_archive_failed', err: String(e) }));
  }
  // Their own opens and closes need no wake: the next due time is computed below, after all of them.
  const { outcome, reports } = await runJobsWithReports('alarm', quietEnv(env), DUE_JOBS, 'unlocked');
  const queriedAt = now();
  let next = queriedAt + MINUTE;
  if (!reports.some(needsAnotherMinute)) {
    try {
      next = await nextDueAt(env, queriedAt);
    } catch (e) {
      console.error(JSON.stringify({ level: 'error', msg: 'jobs.next_due_failed', err: String(e) }));
    }
  }
  // Still due right after the run (work the jobs could not finish): a minute, never a loop.
  if (next <= queriedAt) next = queriedAt + MINUTE;
  return { outcome, next, queriedAt };
}

/** A report that left work for the next minute: a backlog, a failure, a retry, a sheet waiting its turn. */
function needsAnotherMinute(report: unknown): boolean {
  if (typeof report !== 'object' || report === null) return false;
  const r = report as Record<string, unknown>;
  return r.backlog === true || ['failed', 'retry', 'waiting'].some((k) => typeof r[k] === 'number' && r[k] > 0);
}

/** The hourly reconcile: recompute the next due time from D1 and move the JobAlarm to it (a lost wake, a given-up alarm). */
async function reconcileJobAlarm(env: Env): Promise<{ next_due_at: number }> {
  const t = now();
  const due = await nextDueAt(env, t);
  await jobAlarmStub(env).wake(due, t);
  return { next_due_at: due };
}

async function runJobs(cron: string, env: Env, jobs: Job[], mode: 'locked' | 'unlocked'): Promise<CronOutcome> {
  return (await runJobsWithReports(cron, env, jobs, mode)).outcome;
}

async function runJobsWithReports(
  cron: string,
  env: Env,
  jobs: Job[],
  mode: 'locked' | 'unlocked',
): Promise<{ outcome: CronOutcome; reports: unknown[] }> {
  const reports: unknown[] = [];
  const outcomes = await Promise.allSettled(
    jobs.map(async (job) => {
      const started = Date.now();
      const res =
        mode === 'unlocked'
          ? { ran: true as const, result: await job.run(env) }
          : await runAlone(env, `cron:${job.name}`, () => job.run(env), job.ttlMs === undefined ? {} : { ttlMs: job.ttlMs });
      if (res.ran) reports.push(res.result);
      console.log(
        JSON.stringify({
          level: 'info',
          msg: 'cron job',
          job: job.name,
          cron,
          ran: res.ran,
          ms: Date.now() - started,
          result: res.ran ? res.result : undefined,
        }),
      );
      return { name: job.name, ran: res.ran };
    }),
  );
  const outcome = outcomes.map((o, i) => {
    if (o.status === 'fulfilled') return o.value;
    const name = jobs[i]?.name ?? '?';
    console.error(JSON.stringify({ level: 'error', msg: 'cron job failed', job: name, cron, err: String(o.reason) }));
    // A job that threw left its work for the next minute.
    reports.push({ failed: 1 });
    return { name, ran: false };
  });
  return { outcome, reports };
}
