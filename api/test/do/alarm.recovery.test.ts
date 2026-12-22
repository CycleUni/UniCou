/**
 * A failing alarm() must not depend on the platform's 6 retries (Cloudflare docs: Alarms): CourseLive catches
 * the error and re-arms its own alarm with backoff, then converges once the fault is gone.
 */
import { runDurableObjectAlarm, runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { advance, checkIn, clock, d1Sheet, drainAlarms, liveCourse, openSheet } from '../helpers/live';

type Patchable = { pushDueStats: (t: number) => void };

const alarmAt = (stub: Awaited<ReturnType<typeof liveCourse>>['stub']) => runInDurableObject(stub, (_i, state) => state.storage.getAlarm());
const failures = (stub: Awaited<ReturnType<typeof liveCourse>>['stub']) =>
  runInDurableObject(
    stub,
    (_i, state) => state.storage.sql.exec<{ v: string }>(`SELECT v FROM meta WHERE k = 'alarm_failures'`).toArray()[0]?.v ?? null,
  );

describe('alarm recovery', () => {
  it('re-arms itself with growing backoff while evaluate() throws, then converges', async () => {
    const lc = await liveCourse(2);
    const s = await openSheet(lc);
    for (const st of lc.students) await checkIn(lc, st, s.id);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });

    await runInDurableObject(lc.stub, (instance) => {
      (instance as unknown as Patchable).pushDueStats = () => {
        throw new Error('injected');
      };
    });

    const { initialMs, jitter } = POLICY.LIVE_FLUSH_BACKOFF;
    let previousDelay = 0;
    for (let n = 1; n <= 3; n++) {
      const at = await alarmAt(lc.stub);
      expect(at).not.toBeNull();
      if ((at ?? 0) > clock()) advance((at ?? 0) - clock());
      await runDurableObjectAlarm(lc.stub); // must not throw: the error is handled inside alarm()
      expect(await failures(lc.stub)).toBe(String(n));
      const next = await alarmAt(lc.stub);
      const delay = (next ?? 0) - clock();
      expect(delay).toBeGreaterThanOrEqual(Math.floor(initialMs * 2 ** (n - 1) * (1 - jitter)));
      expect(delay).toBeGreaterThan(previousDelay * 0.5); // grows (jitter allows some overlap)
      previousDelay = delay;
    }

    await runInDurableObject(lc.stub, (instance) => {
      delete (instance as unknown as Partial<Patchable>).pushDueStats; // back to the prototype method
    });
    // The fault fires after the unit work, so the sheet may already have settled during the failing runs and
    // no further alarm be due soon; run one successful alarm directly so the failure count resets.
    await runInDurableObject(lc.stub, (instance) => instance.alarm());
    await drainAlarms(lc.stub);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 2 });
    // A successful alarm deletes the failure-count key outright, so no count remains (null, not '').
    expect(await failures(lc.stub)).toBeNull();
  });
});
