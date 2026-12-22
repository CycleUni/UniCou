import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { AppError } from '../../src/lib/errors';
import { POLICY } from '../../src/lib/policy';
import { authBreakerOpen, callAuth, resetAuthBreaker } from '../../src/lib/uniauthCall';

beforeEach(() => {
  resetAuthBreaker();
  vi.spyOn(console, 'warn').mockImplementation(() => undefined);
});
afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
});

const unavailable = (e: unknown) => e instanceof AppError && e.code === 'common.errUnavailable';

describe('callAuth', () => {
  it('returns the Result as is, including an {ok:false} answer (a definite answer is not a failure)', async () => {
    const fn = vi.fn().mockResolvedValue({ ok: false, code: 'common.errNotFound' });
    expect(await callAuth(fn)).toEqual({ ok: false, code: 'common.errNotFound' });
    expect(fn).toHaveBeenCalledTimes(1);
  });

  it('does not retry by default; a read retries once and succeeds', async () => {
    const down = vi.fn().mockRejectedValue(new Error('net'));
    await expect(callAuth(down)).rejects.toSatisfy(unavailable);
    expect(down).toHaveBeenCalledTimes(1);

    const flaky = vi.fn().mockRejectedValueOnce(new Error('net')).mockResolvedValue({ ok: true, data: 1 });
    expect(await callAuth(flaky, { retries: 1 })).toEqual({ ok: true, data: 1 });
    expect(flaky).toHaveBeenCalledTimes(2);
  });

  it('times out a call that never answers (503, no retry for a write)', async () => {
    vi.useFakeTimers();
    const hang = vi.fn(() => new Promise(() => undefined));
    const p = callAuth(hang, { timeoutMs: 100 });
    const assertion = expect(p).rejects.toSatisfy(unavailable);
    await vi.advanceTimersByTimeAsync(150);
    await assertion;
    expect(hang).toHaveBeenCalledTimes(1);
  });

  it('opens after N consecutive failures, answers 503 without calling, and closes after the open window', async () => {
    vi.useFakeTimers();
    const down = vi.fn().mockRejectedValue(new Error('net'));
    for (let i = 0; i < POLICY.UNIAUTH_BREAKER_FAILURES; i++) await expect(callAuth(down)).rejects.toSatisfy(unavailable);
    expect(authBreakerOpen()).toBe(true);
    down.mockClear();
    await expect(callAuth(down)).rejects.toSatisfy(unavailable);
    expect(down).not.toHaveBeenCalled();

    vi.advanceTimersByTime(POLICY.UNIAUTH_BREAKER_OPEN + 1);
    const ok = vi.fn().mockResolvedValue({ ok: true, data: 'back' });
    expect(await callAuth(ok)).toEqual({ ok: true, data: 'back' });
    expect(authBreakerOpen()).toBe(false);
  });

  it('a retried read counts once toward the breaker, not once per try', async () => {
    const down = vi.fn().mockRejectedValue(new Error('net'));
    // Each call tries twice; counting tries would open the breaker halfway through this loop.
    for (let i = 0; i < POLICY.UNIAUTH_BREAKER_FAILURES - 1; i++) {
      await expect(callAuth(down, { retries: 1 })).rejects.toSatisfy(unavailable);
    }
    expect(down).toHaveBeenCalledTimes(2 * (POLICY.UNIAUTH_BREAKER_FAILURES - 1));
    expect(authBreakerOpen()).toBe(false);
    await expect(callAuth(down, { retries: 1 })).rejects.toSatisfy(unavailable);
    expect(authBreakerOpen()).toBe(true);
  });

  it('a success in between resets the count', async () => {
    const down = vi.fn().mockRejectedValue(new Error('net'));
    for (let i = 0; i < POLICY.UNIAUTH_BREAKER_FAILURES - 1; i++) await expect(callAuth(down)).rejects.toSatisfy(unavailable);
    await callAuth(() => Promise.resolve({ ok: true }));
    await expect(callAuth(down)).rejects.toSatisfy(unavailable);
    expect(authBreakerOpen()).toBe(false);
  });
});
