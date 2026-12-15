/** SDD §9.4: attendance push events and roster notifications. */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { createUser } from '../helpers/fixtures';
import { checkIn, clock, connect, drainAlarms, liveCourse, openSheet } from '../helpers/live';

describe('attendance events', () => {
  it('opened → updated (staff only) → closed → settled', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const staff = (await connect(lc, lc.teacher)).socket;
    const student = (await connect(lc, st)).socket;
    staff?.send('hello', {});
    student?.send('hello', {});
    await staff?.next('snapshot');
    await student?.next('snapshot');

    const s = await openSheet(lc);
    expect((await staff?.next('attendance.opened'))?.data).toMatchObject({ attendance_id: s.id });
    await student?.next('attendance.opened');

    await checkIn(lc, st, s.id);
    const upd = await staff?.next('attendance.updated');
    expect(upd?.data).toMatchObject({
      attendance_id: s.id,
      counts: { on_time: 1, absent: 0, roster: 1 },
      changed: { user_id: st.id, status: 'on_time' },
    });

    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    expect((await student?.next('attendance.closed'))?.data).toMatchObject({ attendance_id: s.id, reason: 'manual' });
    await drainAlarms(lc.stub);
    expect((await staff?.next('attendance.settled'))?.data).toEqual({ attendance_id: s.id, record_count: 1 });

    // students never receive staff-only events
    expect(student?.messages.some((m) => m.type === 'attendance.updated' || m.type === 'attendance.settled')).toBe(false);
  });

  it('projector view gets no code pushes and arms no rotation alarm (codes come from REST, SDD §10.11)', async () => {
    const lc = await liveCourse(1);
    await openSheet(lc, { code_required: true });
    const proj = (await connect(lc, lc.teacher)).socket;
    proj?.send('hello', {});
    await proj?.next('snapshot');
    proj?.send('view', { mode: 'projector' });
    // A second round trip: the view change has been handled by the time this snapshot arrives.
    proj?.send('hello', {});
    await proj?.next('snapshot');
    expect(proj?.messages.some((m) => m.type === 'attendance.code')).toBe(false);
    // The next alarm is the sheet's own deadline (or a socket expiry), not the next code step.
    const at = await runInDurableObject(lc.stub, (_o, state) => state.storage.getAlarm());
    expect(at === null || at > clock() + 2 * POLICY.ATT_CODE_STEP).toBe(true);
    const steps = await runInDurableObject(lc.stub, (_o, state) =>
      state.storage.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM meta WHERE k LIKE 'code_step:%'`).one(),
    );
    expect(steps.n).toBe(0);
  });

  it('roster changes notify staff (roster.changed)', async () => {
    const lc = await liveCourse(0);
    const staff = (await connect(lc, lc.teacher)).socket;
    staff?.send('hello', {});
    await staff?.next('snapshot');
    const u = await createUser();
    await call('POST', `/courses/${lc.cid}/members`, { body: { email: u.email }, headers: lc.staffHeaders });
    await staff?.next('roster.changed');
  });

  it('snapshot shows a student their own status', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const s = await openSheet(lc);
    await checkIn(lc, st, s.id);
    const snap = await (
      await call('GET', `/courses/${lc.cid}/live`, {
        headers: { Authorization: `Bearer ${await (await import('../helpers/fixtures')).accessToken(st)}` },
      })
    ).json<{
      attendance: { attendance_id: string; mine: { status: string } | null; counts?: unknown }[];
    }>();
    expect(snap.attendance[0]).toMatchObject({ attendance_id: s.id, mine: { status: 'on_time' } });
    expect(snap.attendance[0]?.counts).toBeUndefined();
  });
});
