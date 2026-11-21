import { env } from 'cloudflare:workers';
import { runDurableObjectAlarm, runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { limiterStub } from '../../src/middleware/rateLimit';

const MIN = 60_000;
// Minute-aligned and a year ahead: a fixed past date would make the GC alarm (due at resetAt) fire at
// once and wipe the counter mid-test.
const T0 = Math.ceil((Date.now() + 365 * 24 * 60 * MIN) / MIN) * MIN;
let n = 0;
const fresh = () => limiterStub(env, `test:${++n}:${crypto.randomUUID()}`);

describe('RateLimiter DO (fixed window)', () => {
  it('allows up to the limit, then refuses without counting further', async () => {
    const s = fresh();
    expect(await s.hit(2, MIN, T0)).toMatchObject({ allowed: true, count: 1, resetAt: T0 + MIN });
    expect(await s.hit(2, MIN, T0 + 1)).toMatchObject({ allowed: true, count: 2 });
    expect(await s.hit(2, MIN, T0 + 2)).toMatchObject({ allowed: false, count: 2 });
    expect(await s.hit(2, MIN, T0 + 3)).toMatchObject({ allowed: false, count: 2 });
  });

  it('starts a new window at the boundary', async () => {
    const s = fresh();
    await s.hit(1, MIN, T0);
    expect((await s.hit(1, MIN, T0 + MIN - 1)).allowed).toBe(false);
    expect(await s.hit(1, MIN, T0 + MIN)).toMatchObject({ allowed: true, count: 1, resetAt: T0 + 2 * MIN });
  });

  it('peek reads without counting; fail counts past the limit', async () => {
    const s = fresh();
    expect(await s.peek(2, MIN, T0)).toMatchObject({ allowed: true, count: 0 });
    await s.fail(2, MIN, T0);
    await s.fail(2, MIN, T0);
    expect(await s.peek(2, MIN, T0)).toMatchObject({ allowed: false, count: 2 });
    expect(await s.fail(2, MIN, T0)).toMatchObject({ count: 3, allowed: false });
  });

  it('reset and the GC alarm clear the counter', async () => {
    const s = fresh();
    await s.fail(1, MIN, T0);
    await s.reset();
    expect((await s.peek(1, MIN, T0)).count).toBe(0);

    await s.fail(1, MIN, T0);
    expect(await runDurableObjectAlarm(s)).toBe(true);
    expect(await runInDurableObject(s, async (_inst, state) => (await state.storage.list()).size)).toBe(0);
  });
});
