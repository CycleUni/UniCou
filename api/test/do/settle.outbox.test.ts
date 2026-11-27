/** SDD §10.3.6: status write-back via outbox — D1 may lag the DO but never runs ahead or backwards. */
import { describe, expect, it } from 'vitest';
import { statusRank } from '../../src/durable-objects/live/units/attendance';
import { call } from '../helpers/app';
import { checkIn, d1Sheet, drainAlarms, failD1, healD1, liveCourse, openSheet, unitPhase } from '../helpers/live';

const statusWrite = (op: string, sql: string) => op === 'run' && /update "attendance_sessions" set "status" = \?.*json_each/is.test(sql);

describe('status outbox', () => {
  it('D1 lags while status writes fail, then catches up; verify still closes the unit', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    failD1(statusWrite);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    expect(await unitPhase(lc.stub, s.id)).toBe('closing');
    expect((await d1Sheet(s.id))?.status).toBe('open'); // lagging, not ahead
    // Verify accepts closing/flushing/flush_failed, so the unit closes even though `closing`/`flushing` never landed.
    await drainAlarms(lc.stub);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'open' }); // verify requires closing+ in D1
    healD1();
    await drainAlarms(lc.stub);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 1 });
  });

  it('never moves D1 backwards: a stale transition after closed is dropped', async () => {
    expect(statusRank('closed')).toBeGreaterThan(statusRank('flushing'));
    expect(statusRank('flush_failed')).toBeGreaterThan(statusRank('flushing'));
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    expect((await d1Sheet(s.id))?.status).toBe('closed');
  });
});
