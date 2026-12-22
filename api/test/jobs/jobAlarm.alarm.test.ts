import { d1 } from '../pg';
/**
 * The JobAlarm through its real alarm handler (runDurableObjectAlarm), not only runNow(): an idle alarm
 * clears itself, a due alarm opens the sheet and re-arms, a wake that lands while the re-arm write is in
 * flight is applied instead of dropped, and consecutive failed runs back off exponentially.
 */
import { env } from 'cloudflare:workers';
import { runDurableObjectAlarm, runInDurableObject } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';
import { createDb, users } from '../../src/db';
import { RETRY_BACKOFF_KEY, retryDelayMs, type JobAlarm } from '../../src/durable-objects/JobAlarm';
import { jobAlarmStub } from '../../src/lib/jobAlarm';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { advance, clock, d1Sheet, failD1, healD1, liveCourse, unitPhase, type LiveCourse } from '../helpers/live';

const MIN = 60_000;
const fresh = () => env.UNICOU_JOB_ALARM.get(env.UNICOU_JOB_ALARM.idFromName(`t-${crypto.randomUUID()}`));

// The real timer is one instance shared by the tests of this file, and D1 is shared too: start each test
// with no alarm and nothing left scheduled or open by an earlier test (as in jobAlarm.test.ts).
beforeEach(async () => {
  await runInDurableObject(jobAlarmStub(env), (_instance, state) => state.storage.deleteAlarm());
  await d1.prepare(`UPDATE attendance_sessions SET status = 'cancelled' WHERE status IN ('scheduled', 'open')`).run();
  await d1.prepare(`UPDATE activities SET status = 'closed' WHERE status IN ('scheduled', 'open')`).run();
});

async function schedule(lc: LiveCourse) {
  const start = new Date(clock() + 8 * 3_600_000 + 86_400_000).toISOString().slice(0, 10);
  const res = await call('POST', `/courses/${lc.cid}/attendance-schedules`, {
    body: {
      mode: 'quick',
      start_date: start,
      end_date: start,
      weekdays: [new Date(`${start}T00:00:00Z`).getUTCDay()],
      time_of_day: '09:00',
      on_time_min: 3,
      late_min: 5,
      auto_open: true,
    },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(201);
  const body = await res.json<{ created_sessions: { id: string; scheduled_open_at: number }[] }>();
  const first = body.created_sessions[0];
  if (!first) throw new Error('no sessions');
  return first;
}

interface Patchable {
  writeAlarm: (target: number) => Promise<number | null>;
}

/**
 * Deliver a wake at the worst moment of a run: inside its first re-arm write, after the next-due query and
 * the re-arm computation, once the write that would drop the wake has landed but before the re-arm loop
 * re-checks for one. The wake is stamped after the query (`receivedAt`), so it may describe a write the
 * query did not see. The patch goes on the instance's writeAlarm method: patching the storage object's
 * methods does not reach the run, because each `ctx.storage` access may hand out a fresh wrapper.
 */
async function injectWakeDuringRearm(g: ReturnType<typeof fresh>, wakeAt: number, receivedAt: number): Promise<void> {
  await runInDurableObject(g, (instance: JobAlarm) => {
    const patchable = instance as unknown as Patchable;
    const writeAlarm = patchable.writeAlarm.bind(instance);
    let injected = false;
    patchable.writeAlarm = async (target: number) => {
      const result = await writeAlarm(target);
      if (!injected) {
        injected = true;
        await instance.wake(wakeAt, receivedAt);
      }
      return result;
    };
  });
}

describe('JobAlarm alarm handler', () => {
  it('an idle alarm really runs and leaves no alarm behind', async () => {
    const g = fresh();
    await g.wake(clock(), clock());
    expect(await g.alarmAt()).toBe(clock());
    expect(await runDurableObjectAlarm(g)).toBe(true);
    expect(await g.alarmAt()).toBeNull();
  });

  it('an alarm run opens its own database client, never the one a direct call opened', async () => {
    // A direct service call in a test opens the module-level unscoped client in the test's I/O context
    // (src/db/index.ts). The alarm is a different context: reusing that socket there is the cross-Durable-Object
    // I/O failure the matrix hit when a fixture's wake fired mid-file, and it also left the test's client broken.
    const direct = () => createDb(env.UNICOU_DB).select({ id: users.id }).from(users).limit(1);
    await direct();
    const g = fresh();
    await g.wake(clock(), clock());
    expect(await runDurableObjectAlarm(g)).toBe(true);
    // Idle: the run's own next-due query succeeded, so no failure retry was armed.
    expect(await g.alarmAt()).toBeNull();
    await direct();
  });

  it('a due alarm opens the scheduled sheet and re-arms for its deadline', async () => {
    const lc = await liveCourse(1);
    const sheet = await schedule(lc);
    advance(sheet.scheduled_open_at - clock() + 5_000);
    const g = fresh();
    await g.wake(clock(), clock());
    expect(await runDurableObjectAlarm(g)).toBe(true);
    expect((await d1Sheet(sheet.id))?.status).toBe('open');
    expect(await unitPhase(lc.stub, sheet.id)).toBe('open');
    const open = await d1.prepare('SELECT closes_at FROM attendance_sessions WHERE id = ?').bind(sheet.id).first<{ closes_at: number }>();
    expect(await g.alarmAt()).toBe((open?.closes_at ?? 0) + POLICY.LIVE_SUBMIT_GRACE_MS + POLICY.LIVE_SWEEP_STUCK_AFTER);
  });

  it('a wake during the re-arm of an idle run is kept, not dropped with the cleared alarm', async () => {
    const g = fresh();
    await g.wake(clock(), clock());
    const wakeAt = clock() + 5 * MIN;
    await injectWakeDuringRearm(g, wakeAt, clock() + MIN);
    expect(await runDurableObjectAlarm(g)).toBe(true);
    // Nothing was due, so without the wake this run would leave no alarm; the wake is the alarm now.
    expect(await g.alarmAt()).toBe(wakeAt);
  });

  it('a wake during the re-arm write moves the alarm earlier than the computed next due time', async () => {
    const lc = await liveCourse(1);
    const sheet = await schedule(lc);
    const g = fresh();
    await g.wake(clock(), clock());
    const wakeAt = clock() + 5 * MIN;
    expect(wakeAt).toBeLessThan(sheet.scheduled_open_at);
    await injectWakeDuringRearm(g, wakeAt, clock() + MIN);
    expect(await runDurableObjectAlarm(g)).toBe(true);
    expect((await d1Sheet(sheet.id))?.status).toBe('scheduled'); // the early run did not open it
    expect(await g.alarmAt()).toBe(wakeAt);
  });
});

describe('JobAlarm failure backoff', () => {
  it('doubles from one minute to a 30-minute cap', () => {
    expect([1, 2, 3, 4, 5, 6, 100].map((failures) => retryDelayMs(failures))).toEqual([1, 2, 4, 8, 16, 30, 30].map((m) => m * MIN));
  });

  it('re-arms failed alarm runs with growing delays, a wake still moves it earlier, and success clears the count', async () => {
    const g = fresh();
    const failingAlarm = async (): Promise<void> => {
      failD1(() => true);
      try {
        expect(await runDurableObjectAlarm(g)).toBe(true);
      } finally {
        healD1();
      }
    };

    await g.wake(clock(), clock());
    await failingAlarm();
    expect(await g.alarmAt()).toBe(clock() + MIN); // first failure: one minute

    await g.wake(clock() + 30_000, clock());
    expect(await g.alarmAt()).toBe(clock() + 30_000); // new work does not wait out the backoff

    advance(30_000);
    await failingAlarm();
    expect(await g.alarmAt()).toBe(clock() + 2 * MIN); // second consecutive failure: two minutes

    advance(2 * MIN);
    await failingAlarm();
    expect(await g.alarmAt()).toBe(clock() + 4 * MIN); // third: four minutes

    advance(4 * MIN);
    expect(await runDurableObjectAlarm(g)).toBe(true); // the database is back and nothing is due
    expect(await g.alarmAt()).toBeNull();
    const stored = await runInDurableObject(g, (_instance, state) => state.storage.get(RETRY_BACKOFF_KEY));
    expect(stored).toBeUndefined();
  });
});
