/** SDD §10.5: a single alarm multiplexes every deadline; it is re-derived from storage after each step. */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { clock, drainAlarms, liveCourse, openSheet } from '../helpers/live';

const alarmAt = (lc: Awaited<ReturnType<typeof liveCourse>>) => runInDurableObject(lc.stub, (_i, state) => state.storage.getAlarm());

describe('alarm multiplexing', () => {
  it('is set to closes_at while open, to effective_end + grace while closing, then to purge_after', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc, { on_time_min: 2, late_min: 3 });
    expect(await alarmAt(lc)).toBe(s.closes_at);
    const t = clock();
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    expect(await alarmAt(lc)).toBe(t + POLICY.LIVE_SUBMIT_GRACE_MS);
    await drainAlarms(lc.stub);
    const purge = await runInDurableObject(
      lc.stub,
      (_i, state) => state.storage.sql.exec<{ p: number }>(`SELECT purge_after AS p FROM live_units WHERE unit_id = ?`, s.id).one().p,
    );
    expect(await alarmAt(lc)).toBe(purge);
  });

  it('a deleted alarm is rebuilt from storage by the next evaluation (settle RPC)', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await runInDurableObject(lc.stub, (_i, state) => state.storage.deleteAlarm());
    expect(await alarmAt(lc)).toBeNull();
    await lc.stub.settle({ courseId: lc.cid });
    expect(await alarmAt(lc)).toBe(s.closes_at);
  });
});
