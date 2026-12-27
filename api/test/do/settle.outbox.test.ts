/** SDD §10.3.6: status write-back via outbox — D1 may lag the DO but never runs ahead or backwards. */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { statusRank } from '../../src/durable-objects/live/units/attendance';
import { call } from '../helpers/app';
import { checkIn, d1Sheet, drainAlarms, failD1, healD1, liveCourse, openSheet, unitPhase } from '../helpers/live';

const statusWrite = (_op: string, sql: string) => /update "attendance_sessions" set "status" = /i.test(sql);

describe('status outbox', () => {
  it('D1 lags while status writes fail, then catches up; verify still closes the unit', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    failD1(statusWrite);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    expect(await unitPhase(lc.stub, s.id)).toBe('closing');
    expect((await d1Sheet(s.id))?.status).toBe('open'); // lagging, not ahead
    // The `flushing` write leads the flush batch, so while status writes fail the whole batch retries and
    // nothing lands; once they heal, flushing + rows + verify commit together (verify accepts closing too).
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

  it('a transition still queued when the sheet closed changes nothing and is not kept', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    const before = await d1Sheet(s.id);
    expect(before?.status).toBe('closed');
    const queued = () =>
      runInDurableObject(lc.stub, (_i, state) => state.storage.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM status_outbox`).one().n);
    await runInDurableObject(lc.stub, (_i, state) => {
      state.storage.sql.exec(
        `INSERT INTO status_outbox (unit_id, kind, target, allowed_from, fields_json, next_at) VALUES (?, 'attendance', 'flush_failed', '["closing","flushing"]', '{}', 0)`,
        s.id,
      );
    });
    expect(await queued()).toBe(1);
    await lc.stub.settle({ courseId: lc.cid, unitId: s.id, kind: 'attendance' });
    expect(await d1Sheet(s.id)).toEqual(before);
    expect(await queued()).toBe(0);
  });
});
