/**
 * runAlone(): run `fn` only if no other invocation holds the named lock (SDD §7 #26, §10.3.6).
 *
 * The lease is renewed while `fn` runs, so ttlMs is no longer a cap on how long the work may take:
 * it is only how long a crashed or wedged holder blocks successors. The renewal loop is a setTimeout
 * chain inside this invocation — Workers has no resident timer, but a cron run is already held open
 * by ctx.waitUntil() (src/index.ts) and a request by its own handler, so the timer fires during the
 * awaits the work is made of. Work that blocks the isolate synchronously for a whole ttl can still
 * miss renewals; the jobs here are database and network awaits, not CPU loops.
 *
 * If renewal reports the lease is gone (it lapsed and a successor took it), the holder is told, not
 * left believing it still holds the lock: `lease.lost` flips, `lease.signal` aborts, and the loss is
 * logged. Nothing can preempt `fn` mid-await, so long work should check the lease at its own write
 * boundaries (lease.assertHeld(), or the token with JobLock.validate()).
 */
import type { Env } from '../env';
import { uuidv7 } from './ids';
import { log } from './log';
import { MINUTE } from './time';

export type RunAloneResult<T> = { ran: true; result: T } | { ran: false };

/** The live hold handed to `fn`: its fencing token and whether the lease has been lost under it. */
export interface JobLease {
  /** Fencing token of this hold; higher than every earlier holder of the same lock name. */
  readonly token: number;
  /** Epoch ms the lease currently runs to; moves out on every successful renewal. */
  expiresAt: number;
  /** True once the lease is known gone or has run past its expiry without a successful renewal. */
  readonly lost: boolean;
  /** Aborts when the lease is lost, for work that can take a signal. */
  readonly signal: AbortSignal;
  /** Throw if the lease is lost; call before a write that must not race a successor. */
  assertHeld(): void;
}

export function lockStub(env: Env, name: string) {
  return env.UNICOU_JOB_LOCK.get(env.UNICOU_JOB_LOCK.idFromName(`lock:${name}`));
}

export async function runAlone<T>(
  env: Env,
  name: string,
  fn: (lease: JobLease) => Promise<T>,
  opts: { ttlMs?: number; renewIntervalMs?: number } = {},
): Promise<RunAloneResult<T>> {
  const stub = lockStub(env, name);
  const owner = uuidv7();
  const ttlMs = opts.ttlMs ?? 5 * MINUTE;
  const acquired = await stub.acquireLease(owner, ttlMs);
  if (acquired === null) return { ran: false };

  const controller = new AbortController();
  let lost = false;
  const lease: JobLease = {
    token: acquired.token,
    expiresAt: acquired.expiresAt,
    get lost() {
      return lost || Date.now() >= lease.expiresAt;
    },
    signal: controller.signal,
    assertHeld() {
      if (lease.lost) throw new Error(`job lock lease lost: ${name}`);
    },
  };
  const markLost = (reason: string) => {
    if (lost) return;
    lost = true;
    log('error', { msg: 'job_lock.lease_lost', lock: name, fence: lease.token, reason });
    controller.abort(new Error(`job lock lease lost: ${name}`));
  };

  // Renew at a third of the ttl: two missed or failed renewals still leave a third chance before
  // expiry. A failed renewal call (not a refusal) retries sooner, but never past the expiry it is
  // trying to extend without the loss becoming visible through lease.lost.
  const renewEveryMs = Math.max(1, opts.renewIntervalMs ?? Math.floor(ttlMs / 3));
  let stopped = false;
  // Read fresh at every check: the finally below flips `stopped` while a renewal is in flight, which
  // control-flow narrowing cannot see, so it would call the post-await checks dead.
  const isStopped = (): boolean => stopped;
  let timer: ReturnType<typeof setTimeout> | undefined;
  const schedule = (delayMs: number) => {
    if (isStopped()) return;
    timer = setTimeout(() => void renew(), delayMs);
  };
  const renew = async (): Promise<void> => {
    if (isStopped() || lost) return;
    try {
      const renewed = await stub.renew(owner, lease.token, ttlMs);
      if (isStopped()) return;
      if (renewed === null) {
        markLost('renewal refused: a successor holds the lock');
        return;
      }
      lease.expiresAt = renewed.expiresAt;
      schedule(renewEveryMs);
    } catch (e) {
      if (isStopped()) return;
      log('warn', { msg: 'job_lock.renew_failed', lock: name, fence: lease.token, err: String(e) });
      schedule(Math.min(renewEveryMs, Math.max(1, Math.floor(ttlMs / 6))));
    }
  };
  schedule(renewEveryMs);

  try {
    return { ran: true, result: await fn(lease) };
  } finally {
    stopped = true;
    if (timer !== undefined) clearTimeout(timer);
    try {
      await stub.release(owner, lease.token);
    } catch (e) {
      // The lease expires on its own; a failed release must not mask the work's own outcome.
      log('warn', { msg: 'job_lock.release_failed', lock: name, fence: lease.token, err: String(e) });
    }
  }
}
