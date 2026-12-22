/**
 * The one way UniCou calls UniAuth over the service binding: `callAuth(() => env.UNICOU_AUTH.getTerms(), …)`.
 *
 *  - Timeout (default POLICY.UNIAUTH_TIMEOUT) by Promise.race. CAVEAT: an RPC stub takes no AbortSignal, so the call is
 *    not cancelled, only abandoned: UniAuth may still finish it. That is why a timed-out call is never retried unless
 *    the caller said it is a read (`retries`), and why a write that timed out is reported as 503 "unavailable", not as
 *    "failed": the caller must treat its outcome as unknown.
 *  - `retries` (default 0) only for read-type RPCs (see READ_RETRIES): another try after a short jittered pause.
 *  - A per-isolate breaker: BREAKER_FAILURES calls in a row that threw or timed out open it for BREAKER_OPEN; while open
 *    every call answers 503 at once, so an unreachable UniAuth costs one timeout per isolate, not one per request. A
 *    call counts once however many tries its retries gave it: counting tries would open the breaker after half as
 *    many read calls as the threshold says, and then block the first call that could have shown UniAuth is back. A
 *    `{ok:false}` Result is a definite answer from UniAuth and counts as a success here. State is per isolate and
 *    best-effort; it needs no storage.
 */
import { AppError } from './errors';
import { log } from './log';
import { POLICY } from './policy';

export interface CallOptions {
  timeoutMs?: number;
  /** Extra tries after a thrown or timed-out call. Reads only. */
  retries?: number;
  /** For the log line. */
  name?: string;
}

/** Retries a read-type RPC is given when its caller does not choose. */
export const READ_RETRIES = 1;

const RETRY_BASE_MS = 60;

let failures = 0;
let openUntil = 0;

/** Tests only: forget the breaker state. */
export function resetAuthBreaker(): void {
  failures = 0;
  openUntil = 0;
}

export function authBreakerOpen(): boolean {
  return Date.now() < openUntil;
}

async function once<T>(fn: () => Promise<T>, timeoutMs: number): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      fn(),
      new Promise<never>((_, reject) => {
        timer = setTimeout(() => {
          reject(new Error('uniauth timeout'));
        }, timeoutMs);
      }),
    ]);
  } finally {
    clearTimeout(timer);
  }
}

const pause = (ms: number) =>
  new Promise<void>((resolve) => {
    setTimeout(resolve, ms);
  });

export async function callAuth<T>(fn: () => Promise<T>, opts: CallOptions = {}): Promise<T> {
  if (authBreakerOpen()) throw new AppError('common.errUnavailable', { extra: { reason: 'uniauth_breaker' } });
  const timeoutMs = opts.timeoutMs ?? POLICY.UNIAUTH_TIMEOUT;
  const tries = 1 + Math.max(0, opts.retries ?? 0);
  let last: unknown;
  for (let i = 0; i < tries; i++) {
    try {
      const r = await once(fn, timeoutMs);
      failures = 0;
      return r;
    } catch (e) {
      last = e;
      if (i + 1 < tries) await pause(RETRY_BASE_MS * 2 ** i * (0.5 + Math.random()));
    }
  }
  // One failed call, one count (see the header): the tries above were this call's retries, not separate calls.
  failures++;
  if (failures >= POLICY.UNIAUTH_BREAKER_FAILURES) {
    openUntil = Date.now() + POLICY.UNIAUTH_BREAKER_OPEN;
    log('warn', { msg: 'uniauth.breaker_open', fn: opts.name, failures });
  }
  log('warn', { msg: 'uniauth.call_failed', fn: opts.name, err: last instanceof Error ? last.message : String(last) });
  throw new AppError('common.errUnavailable', { cause: last, extra: { reason: 'uniauth_unreachable' } });
}
