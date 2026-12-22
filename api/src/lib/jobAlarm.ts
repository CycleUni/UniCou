/**
 * Client side of the JobAlarm DO (durable-objects/JobAlarm.ts): the stub, the best-effort wake, and the "quiet" mark for
 * the env a run passes to its jobs (their own opens and closes need no wake: the run computes the next due time after
 * they finish).
 */
import { getContext } from 'hono/context-storage';
import type { AppEnv, Env } from '../env';
import { now } from './time';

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
 * is caught by the hourly reconcile, and the write that called it must not fail because of the timer.
 */
export async function wakeJobs(env: Env, at: number = now()): Promise<void> {
  if (isQuiet(env)) return;
  try {
    await jobAlarmStub(env).wake(at, now());
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'jobs.wake_failed', err: String(e) }));
  }
}

/**
 * wakeJobs off the response path: the write that triggered it has already committed, so the teacher does not
 * wait for one more DO request. Inside a request it rides waitUntil (the runtime keeps the Worker alive for
 * it after the response); outside one (a job, a queue consumer) it is fire-and-forget. Either way the
 * failure semantics are wakeJobs' own — it never throws, and a lost wake is caught by the hourly reconcile.
 */
export function wakeJobsLater(env: Env, at: number = now()): void {
  if (isQuiet(env)) return;
  const wake = wakeJobs(env, at);
  try {
    getContext<AppEnv>().executionCtx.waitUntil(wake);
  } catch {
    void wake; // no request context (or no executionCtx): best effort, as above
  }
}
