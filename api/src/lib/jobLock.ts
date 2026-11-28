/** runAlone(): run `fn` only if no other invocation holds the named lock (SDD §7 #26, §10.3.6). */
import type { Env } from '../env';
import { uuidv7 } from './ids';
import { MINUTE } from './time';

export type RunAloneResult<T> = { ran: true; result: T } | { ran: false };

export function lockStub(env: Env, name: string) {
  return env.UNICOU_JOB_LOCK.get(env.UNICOU_JOB_LOCK.idFromName(`lock:${name}`));
}

export async function runAlone<T>(env: Env, name: string, fn: () => Promise<T>, opts: { ttlMs?: number } = {}): Promise<RunAloneResult<T>> {
  const stub = lockStub(env, name);
  const owner = uuidv7();
  if (!(await stub.acquire(owner, opts.ttlMs ?? 5 * MINUTE))) return { ran: false };
  try {
    return { ran: true, result: await fn() };
  } finally {
    await stub.release(owner);
  }
}
