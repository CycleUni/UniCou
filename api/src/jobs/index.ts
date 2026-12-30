/**
 * Cron dispatch (SDD §4.2). Each cron run takes ONE lock, `cron:<expression>` (runAlone), and runs its jobs under it, so an
 * overlapping invocation of the same trigger (slow previous run, duplicate trigger) runs nothing. A job is listed under one
 * trigger only, so two triggers never run the same job. One lock per run costs two JobLock writes, not two per job.
 *
 * The time-driven jobs (DUE_JOBS: live sweeper, scheduled attendance, scheduled play) have no cron: the JobAlarm DO's
 * alarm runs them when something is due (durable-objects/JobAlarm.ts). Every cron run wakes the database, so only what has
 * to happen at a given hour stays hourly: the study reminders at the hour each student chose, the paged roster syncs, and the
 * reconcile of that alarm (cheap once the database is awake). An hour in which none of them can have work is skipped before
 * the database is touched (jobs/hourly.ts). Housekeeping runs once a day.
 */
import type { Env } from '../env';
import { jobAlarmStub, quietEnv } from '../lib/jobAlarm';
import { runAlone, type JobLease } from '../lib/jobLock';
import { POLICY } from '../lib/policy';
import { MINUTE, now } from '../lib/time';
import { cleanupUntilDone } from './cleanup';
import { consistencyCheck } from './consistency';
import { archiveEndedTerms, archiveEndedTermsWithDueWork, archiveInactiveCourses } from '../services/courses/lifecycle';
import { learningAlerts } from './learningAlerts';
import { assignmentDueReminders, notificationCleanup } from './notifications';
import { questionSetExpiry } from './questionSetExpiry';
import { selfTeacherExpiry } from './selfTeacherExpiry';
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
  /** Lock lease ttl (runAlone default: 5 min), renewed during the run; a longer ttl only delays takeover after a crash. */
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
    // The students who chose this hour for their daily study reminder (SDD §22.52): has to run every hour.
    { name: 'study-reminders', run: studyRemindersJob, ttlMs: POLICY.HOURLY_JOB_LOCK_TTL },
    // School enrollment APIs (SDD §22.20): daily per school, resuming a paged sync every hour until it is done.
    { name: 'roster-sources', run: rosterSourceJob, ttlMs: POLICY.HOURLY_JOB_LOCK_TTL },
    // Notification center: assignments due within 24 h remind students who have not handed in (dedupe per deadline).
    { name: 'assignment-due-reminders', run: assignmentDueReminders, ttlMs: POLICY.HOURLY_JOB_LOCK_TTL },
  ],
  // Daily at 03:00 Taipei: housekeeping.
  '0 19 * * *': [
    { name: 'consistency', run: consistencyCheck, ttlMs: POLICY.DAILY_JOB_LOCK_TTL },
    // The archive of courses whose term has ended (SDD §22.62).
    { name: 'term-archive', run: (env) => archiveEndedTerms(env, now()), ttlMs: POLICY.DAILY_JOB_LOCK_TTL },
    // And of courses with no end that nobody has used for a year (SDD §22.71).
    { name: 'inactive-archive', run: (env) => archiveInactiveCourses(env, now()), ttlMs: POLICY.DAILY_JOB_LOCK_TTL },
    // Retention windows are days long, so once a day is enough; it keeps going while a step reports a backlog.
    { name: 'cleanup', run: cleanupUntilDone, ttlMs: POLICY.DAILY_JOB_LOCK_TTL },
    // Notification center: inbox rows older than 180 days.
    { name: 'notification-cleanup', run: notificationCleanup, ttlMs: POLICY.DAILY_JOB_LOCK_TTL },
    // AUTH_BACKEND=uniauth (SDD §22.42): the shared school registry; `school.changed` does it at once, this catches up.
    {
      name: 'school-registry',
      run: (env) => (uniauthEnabled(env) ? syncSchoolRegistry(env) : Promise.resolve(null)),
      ttlMs: POLICY.DAILY_JOB_LOCK_TTL,
    },
  ],
  // Daily at 07:00 Taipei: learning alerts, so the staff's push arrives in the morning (SDD §22.23).
  '0 23 * * *': [
    { name: 'learning-alerts', run: learningAlerts },
    // Students' question sets nobody has used for a year (SDD §22.97): here and not at 03:00, because the notice is a push.
    { name: 'question-set-expiry', run: questionSetExpiry },
    // People who made themselves teachers and opened no course (SDD §22.108): pushes too.
    { name: 'self-teacher-expiry', run: selfTeacherExpiry },
  ],
};

export type CronOutcome = { name: string; ran: boolean }[];

export async function runCron(cron: string, env: Env): Promise<CronOutcome> {
  const jobs = CRON_JOBS[cron];
  if (jobs === undefined) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'unknown cron', cron }));
    return [];
  }
  // One lease for the whole run, renewed while it runs (lib/jobLock.ts): the ttl bounds how long a
  // crashed run blocks the next trigger, not how long the run may take.
  const ttlMs = Math.max(...jobs.map((j) => j.ttlMs ?? DEFAULT_LOCK_TTL));
  const res = await runAlone(env, `cron:${cron}`, (lease) => runJobs(cron, env, jobs, lease), { ttlMs });
  if (res.ran) return res.result;
  console.log(JSON.stringify({ level: 'info', msg: 'cron skipped', cron, reason: 'previous run still holds the lock' }));
  return jobs.map((j) => ({ name: j.name, ran: false }));
}

/** runAlone's own default lease. */
const DEFAULT_LOCK_TTL = 5 * MINUTE;

export interface DueRun {
  outcome: CronOutcome;
  /** When to look again (NOTHING_DUE: never, until a wake). */
  next: number;
  /** When the last next-due query was taken: a wake received from then on may describe a write it did not see. */
  queriedAt: number;
  /**
   * `next` is a failure retry one minute out, a placeholder: the JobAlarm stretches it with exponential backoff
   * (durable-objects/JobAlarm.ts). False when `next` is a computed due time, or a backlog/waiting minute that
   * should stay a minute.
   */
  failed: boolean;
}

/**
 * One JobAlarm run. Asks D1 when work is next due; runs the three jobs only when that time has come, then asks again. A
 * run that left work behind, or a query that failed, looks again in a minute (the old cron cadence); when that minute
 * is a failure retry (`failed`), the JobAlarm stretches it with exponential backoff instead of returning every minute
 * for as long as the failure lasts.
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
  if (due > t) return { outcome: DUE_JOBS.map((j) => ({ name: j.name, ran: false })), next: due, queriedAt: t, failed: false };
  // A course whose term is over is archived first (SDD §22.62), so the jobs give up its scheduled work.
  try {
    const archived = await archiveEndedTermsWithDueWork(quietEnv(env), t);
    if (archived > 0) console.log(JSON.stringify({ level: 'info', msg: 'jobs.term_ended_archived', courses: archived }));
  } catch (e) {
    console.error(JSON.stringify({ level: 'error', msg: 'jobs.term_end_archive_failed', err: String(e) }));
  }
  // Their own opens and closes need no wake: the next due time is computed below, after all of them.
  const { outcome, reports } = await runJobsWithReports('alarm', quietEnv(env), DUE_JOBS);
  const queriedAt = now();
  let next = queriedAt + MINUTE;
  // A failure report (including a job that threw) makes that minute a backoff retry; a backlog or a waiting sheet
  // alone keeps the one-minute cadence, because work is progressing or waiting its turn.
  let failed = reports.some(needsBackoff);
  if (!reports.some(needsAnotherMinute)) {
    try {
      next = await nextDueAt(env, queriedAt);
    } catch (e) {
      failed = true;
      console.error(JSON.stringify({ level: 'error', msg: 'jobs.next_due_failed', err: String(e) }));
    }
  }
  // Still due right after the run (work the jobs could not clear): a retry, never a loop. It counts as a failure for
  // the backoff, so work that stays due without progress is not rechecked every minute without bound; a wake for new
  // work still moves the alarm earlier.
  if (next <= queriedAt) {
    next = queriedAt + MINUTE;
    failed = true;
  }
  return { outcome, next, queriedAt, failed };
}

/** A report that left work for the next minute: a backlog, a failure, a retry, a sheet waiting its turn. */
function needsAnotherMinute(report: unknown): boolean {
  if (typeof report !== 'object' || report === null) return false;
  const r = report as Record<string, unknown>;
  return r.backlog === true || (typeof r.waiting === 'number' && r.waiting > 0) || needsBackoff(report);
}

/** A report that failed rather than merely leaving work: its retry backs off instead of returning every minute. */
function needsBackoff(report: unknown): boolean {
  if (typeof report !== 'object' || report === null) return false;
  const r = report as Record<string, unknown>;
  return ['failed', 'retry'].some((k) => typeof r[k] === 'number' && r[k] > 0);
}

/** The hourly reconcile: recompute the next due time from D1 and move the JobAlarm to it (a lost wake, a given-up alarm). */
async function reconcileJobAlarm(env: Env): Promise<{ next_due_at: number }> {
  const t = now();
  const due = await nextDueAt(env, t);
  await jobAlarmStub(env).wake(due, t);
  return { next_due_at: due };
}

async function runJobs(cron: string, env: Env, jobs: Job[], lease?: JobLease): Promise<CronOutcome> {
  return (await runJobsWithReports(cron, env, jobs, lease)).outcome;
}

async function runJobsWithReports(
  cron: string,
  env: Env,
  jobs: Job[],
  lease?: JobLease,
): Promise<{ outcome: CronOutcome; reports: unknown[] }> {
  const reports: unknown[] = [];
  // One job after another: jobs share the run's one database connection, which hangs when queries overlap (Hyperdrive).
  const outcomes: PromiseSettledResult<{ name: string; ran: boolean }>[] = [];
  for (const job of jobs) {
    // Fencing at the job boundary: if the lease lapsed and a successor took the lock, starting more
    // work here would overlap that successor. A job already running cannot be preempted; the jobs are
    // idempotent or deduped (see each job), so the boundary is where stopping is both possible and enough.
    if (lease?.lost) {
      console.error(JSON.stringify({ level: 'error', msg: 'cron job skipped: lock lease lost', job: job.name, cron }));
      reports.push({ failed: 1 });
      outcomes.push({ status: 'fulfilled', value: { name: job.name, ran: false } });
      continue;
    }
    const started = Date.now();
    try {
      // The caller holds the lock (cron) or needs none (the JobAlarm runs one alarm at a time).
      const result = await job.run(env);
      reports.push(result);
      console.log(JSON.stringify({ level: 'info', msg: 'cron job', job: job.name, cron, ran: true, ms: Date.now() - started, result }));
      outcomes.push({ status: 'fulfilled', value: { name: job.name, ran: true } });
    } catch (reason) {
      outcomes.push({ status: 'rejected', reason });
    }
  }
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
