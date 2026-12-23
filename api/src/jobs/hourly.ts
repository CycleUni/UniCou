/**
 * The hourly cron without waking the database for nothing (SDD §22.77): a suspended Neon compute stays up five minutes
 * per wake, so 24 empty runs a day cost about 15 CU-hours a month. Each run leaves the time the next one can have work
 * with the JobAlarm DO, and the cron asks that first. Writes that create work for these jobs clear it
 * (middleware/jobsWake.ts HOURLY_WORK_ROUTES), a wake that failed to arrive leaves a mark in KV (lib/jobAlarm.ts), and
 * whatever neither tells of waits at most HOURLY_IDLE_MAX. When in doubt it runs, as it always did.
 */
import { and, eq, gt, isNull, like, sql } from 'drizzle-orm';
import { assignments, createDb, runBatch, schoolRosterSources, users } from '../db';
import { studyReminders } from '../db/review';
import type { Env } from '../env';
import { jobAlarmStub, takeLostWake } from '../lib/jobAlarm';
import { POLICY } from '../lib/policy';
import { DAY, HOUR, now } from '../lib/time';
import { runCron, type CronOutcome } from './index';

export const HOURLY_CRON = '17 * * * *';
const TAIPEI_OFFSET = 8 * HOUR;

/** When the hourly jobs next have something to do, after a run at `t`. Each part mirrors what its job looks for. */
export async function nextHourlyAt(env: Env, t: number): Promise<number> {
  const db = createDb(env.UNICOU_DB);
  const [hours, [source], [assignment]] = await runBatch(db, [
    // jobs/studyReminders.ts: the hours (Taipei) somebody has a reminder on at.
    db
      .selectDistinct({ hour: studyReminders.hour })
      .from(studyReminders)
      .innerJoin(users, eq(users.id, studyReminders.userId))
      .where(and(isNull(users.deletedAt), like(users.notifyPrefsJson, '%"study_reminder":true%'))),
    // services/schools/rosterSource.ts: mid-sync or never run is due now, else a day after the last full sync.
    db
      .select({
        at: sql<
          number | null
        >`MIN(CASE WHEN ${schoolRosterSources.cursor} IS NOT NULL THEN 0 ELSE COALESCE(${schoolRosterSources.lastRunAt} + ${DAY}::bigint, 0) END)`,
      })
      .from(schoolRosterSources)
      .where(eq(schoolRosterSources.enabled, true)),
    // jobs/notifications.ts: the next deadline to come within a day.
    db
      .select({ at: sql<number | null>`MIN(${assignments.dueAt}) - ${DAY}::bigint` })
      .from(assignments)
      .where(and(eq(assignments.status, 'published'), isNull(assignments.deletedAt), gt(assignments.dueAt, t + DAY))),
  ]);
  const hourStart = Math.floor(t / HOUR) * HOUR;
  const local = new Date(t + TAIPEI_OFFSET).getUTCHours();
  return Math.min(
    hourStart + POLICY.HOURLY_IDLE_MAX,
    ...hours.map(({ hour }) => hourStart + ((hour - local + 24) % 24 || 24) * HOUR),
    source?.at ?? Infinity,
    assignment?.at ?? Infinity,
  );
}

async function mayHaveWork(env: Env, t: number): Promise<boolean> {
  try {
    return (await jobAlarmStub(env).hourlyAt()) <= t || (await takeLostWake(env));
  } catch {
    return true;
  }
}

/** The hourly jobs, if they can have work. `awake`: a daily run follows in the same invocation, so the database wakes anyway. */
export async function runHourly(env: Env, awake: boolean): Promise<CronOutcome | null> {
  const began = now();
  if (!awake && !(await mayHaveWork(env, began))) {
    console.log(JSON.stringify({ level: 'info', msg: 'cron idle', cron: HOURLY_CRON }));
    return null;
  }
  const outcome = await runCron(HOURLY_CRON, env);
  try {
    // Something did not run: look again next hour.
    const next = outcome.every((o) => o.ran) ? await nextHourlyAt(env, now()) : 0;
    await jobAlarmStub(env).planHourly(next, began);
  } catch (e) {
    // The time stored before has passed already, so the next hour runs.
    console.warn(JSON.stringify({ level: 'warn', msg: 'jobs.hourly_plan_failed', err: String(e) }));
  }
  return outcome;
}
