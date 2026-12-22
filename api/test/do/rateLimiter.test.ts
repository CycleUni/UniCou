import { env } from 'cloudflare:workers';
import { evictDurableObject, runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { limiterStub } from '../../src/middleware/rateLimit';

const HOUR_MS = 3_600_000;
const key = () => `t-${crypto.randomUUID()}`;
/** Start of the current hour window, so an alarm set for its end stays in the future during the test. */
const windowStart = () => Math.floor(Date.now() / HOUR_MS) * HOUR_MS;

describe('RateLimiter DO', () => {
  it('sets the garbage-collection alarm only on the first counted event of a window', async () => {
    const s = limiterStub(env, key());
    const start = windowStart();
    expect((await s.hit(10, HOUR_MS, start + 1)).count).toBe(1);
    expect(await runInDurableObject(s, (_inst, state) => state.storage.getAlarm())).toBe(start + HOUR_MS);
    // Remove the alarm behind the object's back: later hits in the same window must not rewrite it.
    // (Re-setting the same time on every hit would spend one more row written per hit.)
    await runInDurableObject(s, (_inst, state) => state.storage.deleteAlarm());
    expect((await s.hit(10, HOUR_MS, start + 2)).count).toBe(2);
    expect((await s.fail(10, HOUR_MS, start + 3)).count).toBe(3);
    expect(await runInDurableObject(s, (_inst, state) => state.storage.getAlarm())).toBeNull();
  });

  it('keeps the count across eviction and re-arms the alarm in the next window', async () => {
    const s = limiterStub(env, key());
    const start = windowStart();
    await s.hit(2, HOUR_MS, start + 1);
    await s.hit(2, HOUR_MS, start + 2);
    await evictDurableObject(s);
    // The count lives in storage, so eviction does not reset it and the limit still holds.
    expect(await s.peek(2, HOUR_MS, start + 3)).toMatchObject({ count: 2, allowed: false });
    expect((await s.hit(2, HOUR_MS, start + 4)).allowed).toBe(false);
    // First event of the next window counts from one and sets that window's alarm.
    const next = start + HOUR_MS;
    expect(await s.hit(2, HOUR_MS, next + 1)).toMatchObject({ count: 1, allowed: true, resetAt: next + HOUR_MS });
    expect(await runInDurableObject(s, (_inst, state) => state.storage.getAlarm())).toBe(next + HOUR_MS);
  });

  it('alarm clears an ended window but not one still running', async () => {
    const s = limiterStub(env, key());
    const start = windowStart();
    await s.hit(10, HOUR_MS, start + 1);
    // A stale alarm firing inside the window re-arms instead of clearing the count.
    await runInDurableObject(s, (inst) => inst.alarm());
    expect((await s.peek(10, HOUR_MS, start + 2)).count).toBe(1);
    expect(await runInDurableObject(s, (_inst, state) => state.storage.getAlarm())).toBe(start + HOUR_MS);
  });
});
