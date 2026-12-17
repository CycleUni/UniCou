import { cronsFor } from '../../src/index';
import { env } from 'cloudflare:workers';
import { createScheduledController, createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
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
    ]);
    expect(await runCron('0 19 * * *', env)).toEqual([
      { name: 'consistency', ran: true },
      { name: 'term-archive', ran: true },
      { name: 'cleanup', ran: true },
      { name: 'school-registry', ran: true },
    ]);
  });

  it('lists each job under one trigger only', () => {
    const names = Object.values(CRON_JOBS).flatMap((jobs) => jobs.map((j) => j.name));
    expect(new Set(names).size).toBe(names.length);
  });

  it('takes one lock per run: an overlapping run of the same trigger runs nothing, another trigger is not blocked', async () => {
    const stub = lockStub(env, 'cron:17 * * * *');
    const acquire = vi.spyOn(JobLock.prototype, 'acquire');
    expect(await stub.acquire('someone-else', 60_000)).toBe(true);
    try {
      expect(await runCron('17 * * * *', env)).toEqual([
        { name: 'job-alarm-reconcile', ran: false },
        { name: 'study-reminders', ran: false },
        { name: 'roster-sources', ran: false },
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
