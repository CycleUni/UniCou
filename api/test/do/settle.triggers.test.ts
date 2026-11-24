/** SDD §10.3.2 / §10.3.3: what ends a live attendance unit and how closing → flushing is timed. */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { advance, checkIn, clock, d1Sheet, drainAlarms, liveCourse, openSheet, unitPhase } from '../helpers/live';

describe('end triggers', () => {
  it('timer: closes_at reached by the alarm → closing (reason timer) → closed', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc, { on_time_min: 1, late_min: 1 });
    await drainAlarms(lc.stub);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', close_reason: 'timer', closed_at: s.closes_at });
  });

  it('manual close sets effective_end_at to the request time', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    advance(10_000);
    const t = clock();
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', close_reason: 'manual', closed_at: t });
  });

  it('hard cap ends a unit without a timer', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await runInDurableObject(lc.stub, (_i, state) => {
      state.storage.sql.exec(`UPDATE live_units SET ends_at = NULL WHERE unit_id = ?`, s.id);
    });
    await drainAlarms(lc.stub, { until: clock() + POLICY.ATT_WINDOW_MAX_MIN * 60_000 + 60_000 });
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', close_reason: 'hard_cap' });
  });

  it('a timer firing after a manual close keeps the earlier effective end (single settle)', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc, { on_time_min: 1, late_min: 0 });
    advance(30_000);
    const t = clock();
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', closed_at: t, close_reason: 'manual' });
  });
});

describe('closing grace (LIVE_SUBMIT_GRACE_MS)', () => {
  it('accepts check-ins up to effective_end + grace, rejects after; seal happens at grace end', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    const s = await openSheet(lc);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    expect(await unitPhase(lc.stub, s.id)).toBe('closing');
    advance(POLICY.LIVE_SUBMIT_GRACE_MS); // exactly at the edge: still accepted
    expect((await checkIn(lc, a ?? lc.teacher, s.id)).status).toBe(200);
    advance(1);
    expect(await errCode(await checkIn(lc, b ?? lc.teacher, s.id))).toBe('attendance.errClosed');
    await drainAlarms(lc.stub, { max: 1 });
    expect(await unitPhase(lc.stub, s.id)).not.toBe('closing');
    await drainAlarms(lc.stub);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 1 });
  });
});
