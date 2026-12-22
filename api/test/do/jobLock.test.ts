import { cronsFor } from '../../src/index';
import { env } from 'cloudflare:workers';
import {
  createScheduledController,
  createExecutionContext,
  evictDurableObject,
  runDurableObjectAlarm,
  runInDurableObject,
  waitOnExecutionContext,
} from 'cloudflare:test';
import { describe, expect, it, vi } from 'vitest';
import { JobLock } from '../../src/durable-objects/JobLock';
import worker from '../../src/index';
import { CRON_JOBS, DUE_JOBS, runCron } from '../../src/jobs';
import { lockStub, runAlone } from '../../src/lib/jobLock';

const T0 = 1_790_000_000_000;
const name = () => `t-${crypto.randomUUID()}`;

describe('JobLock DO', () => {
  it('grants one holder at a time; only the holder can release', async () => {
    const s = lockStub(env, name());
    expect(await s.acquire('a', 1000, T0)).toBe(true);
    expect(await s.acquire('b', 1000, T0 + 1)).toBe(false);
    expect(await s.release('b')).toBe(false);
    expect(await s.holder(T0 + 2)).toBe('a');
    expect(await s.release('a')).toBe(true);
    expect(await s.acquire('b', 1000, T0 + 3)).toBe(true);
  });

  it('expired leases can be taken over, and the stale holder cannot free the new lease', async () => {
    const s = lockStub(env, name());
    await s.acquire('a', 1000, T0);
    expect(await s.acquire('b', 1000, T0 + 1000)).toBe(true);
    expect(await s.release('a')).toBe(false);
    expect(await s.holder(T0 + 1500)).toBe('b');
  });

  it('re-acquire by the same owner extends the lease', async () => {
    const s = lockStub(env, name());
    await s.acquire('a', 1000, T0);
    await s.acquire('a', 1000, T0 + 900);
    expect(await s.acquire('b', 1000, T0 + 1500)).toBe(false);
  });
});

describe('runAlone', () => {
  it('runs exactly one of two overlapping invocations', async () => {
    const n = name();
    let release!: () => void;
    const gate = new Promise<void>((r) => (release = r));
    let runs = 0;
    const first = runAlone(env, n, async () => {
      runs++;
      await gate;
      return 'first';
    });
    await new Promise((r) => setTimeout(r, 20));
    const second = await runAlone(env, n, () => {
      runs++;
      return Promise.resolve('second');
    });
    expect(second).toEqual({ ran: false });
    release();
    expect(await first).toEqual({ ran: true, result: 'first' });
    expect(runs).toBe(1);
    expect(await runAlone(env, n, () => Promise.resolve('third'))).toEqual({ ran: true, result: 'third' });
  });

  it('releases the lock when the job throws', async () => {
    const n = name();
    await expect(runAlone(env, n, () => Promise.reject(new Error('boom')))).rejects.toThrow('boom');
    expect((await runAlone(env, n, () => Promise.resolve(1))).ran).toBe(true);
  });
});

describe('cron dispatch', () => {
  it('declares a job list for every cron trigger in wrangler.jsonc', () => {
    expect(Object.keys(CRON_JOBS).sort()).toEqual(['0 19 * * *', '0 23 * * *', '17 * * * *'].sort());
    // The time-driven jobs have no cron: the JobAlarm DO runs them when something is due.
    expect(DUE_JOBS.map((j) => j.name)).toEqual(['live-sweeper', 'scheduled-attendance', 'scheduled-activities']);
  });

  it('runs the hourly and daily jobs through the scheduled handler', async () => {
    const ctx = createExecutionContext();
    worker.scheduled(createScheduledController({ cron: '17 * * * *', scheduledTime: Date.now() }), env, ctx);
    await waitOnExecutionContext(ctx);
    expect(await runCron('17 * * * *', env)).toEqual([
      { name: 'job-alarm-reconcile', ran: true },
      { name: 'study-reminders', ran: true },
      { name: 'roster-sources', ran: true },
      { name: 'assignment-due-reminders', ran: true },
    ]);
    expect(await runCron('0 19 * * *', env)).toEqual([
      { name: 'consistency', ran: true },
      { name: 'term-archive', ran: true },
      { name: 'inactive-archive', ran: true },
      { name: 'cleanup', ran: true },
      { name: 'notification-cleanup', ran: true },
      { name: 'school-registry', ran: true },
    ]);
  });

  it('lists each job under one trigger only', () => {
    const names = Object.values(CRON_JOBS).flatMap((jobs) => jobs.map((j) => j.name));
    expect(new Set(names).size).toBe(names.length);
  });

  it('takes one lock per run: an overlapping run of the same trigger runs nothing, another trigger is not blocked', async () => {
    const stub = lockStub(env, 'cron:17 * * * *');
    const acquire = vi.spyOn(JobLock.prototype, 'acquireLease');
    expect(await stub.acquire('someone-else', 60_000)).toBe(true);
    try {
      expect(await runCron('17 * * * *', env)).toEqual([
        { name: 'job-alarm-reconcile', ran: false },
        { name: 'study-reminders', ran: false },
        { name: 'roster-sources', ran: false },
        { name: 'assignment-due-reminders', ran: false },
      ]);
      expect((await runCron('0 23 * * *', env)).every((o) => o.ran)).toBe(true);
    } finally {
      await stub.release('someone-else');
    }
    acquire.mockClear();
    await runCron('17 * * * *', env);
    expect(acquire).toHaveBeenCalledTimes(1);
  });

  it('the hourly cron also runs the daily schedules in their hours (UTC 19 and 23)', () => {
    const at = (h: number) => Date.UTC(2026, 0, 5, h, 17);
    expect(cronsFor('17 * * * *', at(3))).toEqual(['17 * * * *']);
    expect(cronsFor('17 * * * *', at(19))).toEqual(['17 * * * *', '0 19 * * *']);
    expect(cronsFor('17 * * * *', at(23))).toEqual(['17 * * * *', '0 23 * * *']);
    expect(cronsFor('0 19 * * *', at(19))).toEqual(['0 19 * * *']);
  });

  it('ignores unknown crons', async () => {
    expect(await runCron('*/5 * * * *', env)).toEqual([]);
  });
});

describe('cron lock leases', () => {
  it("the hourly and daily housekeeping jobs ask for a lease longer than runAlone's 5-minute default", () => {
    for (const job of [...(CRON_JOBS['17 * * * *'] ?? []), ...(CRON_JOBS['0 19 * * *'] ?? [])])
      expect(job.ttlMs).toBeGreaterThan(5 * 60_000);
  });

  it('runAlone holds the lease for the requested ttl', async () => {
    const n = name();
    let heldFor = 0;
    await runAlone(
      env,
      n,
      async () => {
        const stub = lockStub(env, n);
        // 10 minutes ahead: a default 5-minute lease would already have lapsed.
        heldFor = (await stub.holder(Date.now() + 10 * 60_000)) === null ? 0 : 10;
      },
      { ttlMs: 15 * 60_000 },
    );
    expect(heldFor).toBe(10);
  });
});

describe('lease renewal and fencing', () => {
  const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

  it('renewal holds past the original ttl; a successor gets a higher token and the stale holder is fenced out', async () => {
    const s = lockStub(env, name());
    const first = await s.acquireLease('a', 1000, T0);
    expect(first).toEqual({ token: 1, expiresAt: T0 + 1000 });
    // Renewed before expiry, the hold now runs past where the original lease would have lapsed.
    expect(await s.renew('a', 1, 1000, T0 + 900)).toEqual({ token: 1, expiresAt: T0 + 1900 });
    expect(await s.acquireLease('b', 1000, T0 + 1500)).toBeNull();
    expect(await s.validate('a', 1, T0 + 1500)).toBe(true);
    // No renewal after that: the lease lapses and a successor takes it with the next token.
    expect(await s.acquireLease('b', 1000, T0 + 1900)).toEqual({ token: 2, expiresAt: T0 + 2900 });
    expect(await s.renew('a', 1, 1000, T0 + 1950)).toBeNull();
    expect(await s.validate('a', 1, T0 + 1950)).toBe(false);
    expect(await s.validate('b', 2, T0 + 1950)).toBe(true);
    expect(await s.release('a', 1)).toBe(false);
    expect(await s.release('b', 1)).toBe(false);
    expect(await s.release('b', 2)).toBe(true);
    // The counter survives release: tokens are never reused for this lock name.
    expect((await s.acquireLease('c', 1000, T0 + 2000))?.token).toBe(3);
  });

  it('re-acquiring as the same live owner keeps the token; renewing an expired but untaken lease succeeds', async () => {
    const s = lockStub(env, name());
    await s.acquireLease('a', 1000, T0);
    expect(await s.acquireLease('a', 1000, T0 + 500)).toEqual({ token: 1, expiresAt: T0 + 1500 });
    expect(await s.renew('a', 1, 1000, T0 + 2000)).toEqual({ token: 1, expiresAt: T0 + 3000 });
    expect(await s.acquireLease('b', 1000, T0 + 2500)).toBeNull();
  });

  it('runAlone renews during the work, so work outlasting one ttl still excludes a second run', async () => {
    const n = name();
    let lostAtEnd: boolean | null = null;
    const first = runAlone(
      env,
      n,
      async (lease) => {
        await sleep(700);
        lostAtEnd = lease.lost;
        return lease.token;
      },
      { ttlMs: 300 },
    );
    await sleep(450); // past the original 300 ms ttl: only renewal keeps the second run out
    expect(await runAlone(env, n, () => Promise.resolve('second'), { ttlMs: 300 })).toEqual({ ran: false });
    const done = await first;
    expect(done.ran).toBe(true);
    expect(lostAtEnd).toBe(false);
    // Released at the end, so the next run goes ahead at once.
    expect((await runAlone(env, n, () => Promise.resolve('third'), { ttlMs: 300 })).ran).toBe(true);
  });

  it('a holder whose lease is taken over learns it lost the lock', async () => {
    const n = name();
    const seen: { lost: boolean; aborted: boolean; assertThrew: boolean } = { lost: false, aborted: false, assertThrew: false };
    await runAlone(
      env,
      n,
      async (lease) => {
        // Simulate the lease lapsing and a successor taking over while this holder was stalled.
        const stub = lockStub(env, n);
        await runInDurableObject(stub, (_inst, state) => state.storage.delete('lease'));
        await stub.acquireLease('successor', 60_000);
        await sleep(350); // at least one renewal attempt (ttl / 3 = 100 ms) must observe the takeover
        seen.lost = lease.lost;
        seen.aborted = lease.signal.aborted;
        try {
          lease.assertHeld();
        } catch {
          seen.assertThrew = true;
        }
      },
      { ttlMs: 300 },
    );
    expect(seen).toEqual({ lost: true, aborted: true, assertThrew: true });
    // The stale holder's release did not free the successor.
    expect(await lockStub(env, n).holder()).toBe('successor');
  });

  it('a crashed holder blocks only until expiry, and the alarm recycles the lease row', async () => {
    const s = lockStub(env, name());
    const first = await s.acquireLease('crashed', 50);
    await sleep(90);
    expect(await s.holder()).toBeNull();
    await runDurableObjectAlarm(s); // may already have fired on its own; either way the row is gone
    const keys = await runInDurableObject(s, async (_inst, state) => [...(await state.storage.list()).keys()]);
    expect(keys).toEqual(['fence']);
    expect((await s.acquireLease('next', 1000))?.token).toBe((first?.token ?? 0) + 1);
  });

  it('lease and fencing counter survive eviction', async () => {
    const s = lockStub(env, name());
    const first = await s.acquireLease('a', 60_000);
    try {
      await evictDurableObject(s);
    } catch {
      // Not running right now is equivalent to having been evicted.
    }
    expect(await s.holder()).toBe('a');
    expect(await s.validate('a', first?.token ?? -1)).toBe(true);
    expect((await s.renew('a', first?.token ?? -1, 60_000))?.token).toBe(first?.token);
    expect(await s.release('a', first?.token)).toBe(true);
    expect((await s.acquireLease('b', 60_000))?.token).toBe((first?.token ?? 0) + 1);
  });
});
