/**
 * Client side of the JobAlarm DO (durable-objects/JobAlarm.ts): the stub, the best-effort wake, and the "quiet" mark for
 * the env a run passes to its jobs (their own opens and closes need no wake: the run computes the next due time after
 * they finish).
 */
import { getContext } from 'hono/context-storage';
import type { AppEnv, Env } from '../env';
import { MINUTE, now } from './time';

export function jobAlarmStub(env: Env) {
  return env.UNICOU_JOB_ALARM.get(env.UNICOU_JOB_ALARM.idFromName('jobs:due'));
}

const quietEnvs = new WeakSet<object>();

/** A copy of `env` whose live writes do not wake the timer (the run itself). */
export function quietEnv(env: Env): Env {
  const copy = { ...env };
  quietEnvs.add(copy);
  return copy;
}

export function isQuiet(env: Env): boolean {
  return quietEnvs.has(env);
}

/**
 * Tell the timer that due work may exist from `at` on (default: now, i.e. "look again now"). Never throws: a lost wake
 * is noted for the hourly reconcile, and the write that called it must not fail because of the timer.
 */
export async function wakeJobs(env: Env, at: number = now()): Promise<void> {
  if (isQuiet(env)) return;
  try {
    await jobAlarmStub(env).wake(at, now());
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'jobs.wake_failed', err: String(e) }));
    await noteLostWake(env);
  }
}

/** Tell the hourly cron that its jobs may have work (jobs/hourly.ts). Never throws, like `wakeJobs`. */
export async function wakeHourly(env: Env): Promise<void> {
  try {
    await jobAlarmStub(env).hourlyWork(now());
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'jobs.wake_failed', err: String(e) }));
    await noteLostWake(env);
  }
}

const LOST_WAKE_KEY = 'jobs:wake-lost';
let lostNotedAt = 0;

/** The next hourly run then happens whatever the timer says. At most one KV write a minute per isolate (1,000 a day free). */
async function noteLostWake(env: Env): Promise<void> {
  if (now() - lostNotedAt < MINUTE) return;
  lostNotedAt = now();
  await env.UNICOU_KV.put(LOST_WAKE_KEY, '1', { expirationTtl: 86_400 }).catch(() => undefined);
}

export async function takeLostWake(env: Env): Promise<boolean> {
  if ((await env.UNICOU_KV.get(LOST_WAKE_KEY)) === null) return false;
  await env.UNICOU_KV.delete(LOST_WAKE_KEY);
  return true;
}

/**
 * wakeJobs off the response path: the write that triggered it has already committed, so the teacher does not
 * wait for one more DO request. Inside a request it rides waitUntil (the runtime keeps the Worker alive for
 * it after the response); outside one (a job, a queue consumer) it is fire-and-forget. Either way the
 * failure semantics are wakeJobs' own — it never throws, and a lost wake is caught by the hourly cron's reconcile (within HOURLY_IDLE_MAX).
 */
export function wakeJobsLater(env: Env, at: number = now()): void {
  if (isQuiet(env)) return;
  later(wakeJobs(env, at));
}

export function wakeHourlyLater(env: Env): void {
  later(wakeHourly(env));
}

function later(wake: Promise<void>): void {
  try {
    getContext<AppEnv>().executionCtx.waitUntil(wake);
  } catch {
    void wake; // no request context (or no executionCtx): best effort, as above
  }
}
