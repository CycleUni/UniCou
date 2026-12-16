/**
 * Cron dispatch (SDD §4.2). Every job runs under runAlone(<job name>) so overlapping invocations
 * (slow previous run, duplicate trigger) never execute the same job concurrently.
 */
import type { Env } from '../env';
import { runAlone } from '../lib/jobLock';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
import { cleanup } from './cleanup';
import { consistencyCheck } from './consistency';
import { archiveEndedTerms } from '../services/courses/lifecycle';
import { learningAlerts } from './learningAlerts';
import { liveSweeper } from './liveSweeper';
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

export const CRON_JOBS: Record<string, Job[]> = {
  '* * * * *': [
    { name: 'live-sweeper', run: liveSweeper },
    { name: 'scheduled-attendance', run: scheduledAttendanceOpen },
    { name: 'scheduled-activities', run: scheduledActivityPlay },
  ],
  '17 * * * *': [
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

export async function runCron(cron: string, env: Env): Promise<{ name: string; ran: boolean }[]> {
  const jobs = CRON_JOBS[cron];
  if (jobs === undefined) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'unknown cron', cron }));
    return [];
  }
  const outcomes = await Promise.allSettled(
    jobs.map(async (job) => {
      const started = Date.now();
      const res = await runAlone(env, `cron:${job.name}`, () => job.run(env), job.ttlMs === undefined ? {} : { ttlMs: job.ttlMs });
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
  return outcomes.map((o, i) => {
    if (o.status === 'fulfilled') return o.value;
    const name = jobs[i]?.name ?? '?';
    console.error(JSON.stringify({ level: 'error', msg: 'cron job failed', job: name, cron, err: String(o.reason) }));
    return { name, ran: false };
  });
}
