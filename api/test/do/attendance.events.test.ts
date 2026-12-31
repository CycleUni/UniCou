/** SDD §9.4: attendance push events and roster notifications. */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { createUser } from '../helpers/fixtures';
import { checkIn, clock, connect, drainAlarms, hello, liveCourse, openSheet } from '../helpers/live';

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

  it('each change carries the rev, time and kind of leave of the record: on a check-in, an override and after coming back', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const staff = (await connect(lc, lc.teacher)).socket;
    await hello(staff);
    const s = await openSheet(lc);
    const lastSeq = (await staff?.next('attendance.opened'))?.seq ?? 0;
    const override = (user: string, body: Record<string, unknown>) =>
      call('PATCH', `/attendance/${s.id}/records/${user}`, { body, headers: lc.staffHeaders });

    await checkIn(lc, a, s.id);
    const checkedIn = { user_id: a.id, status: 'on_time', gps_flag: 'none', rev: 1, checked_in_at: clock(), leave_type: null };
    expect((await staff?.next('attendance.updated'))?.data.changed).toEqual(checkedIn);
    await override(b.id, { rev: 0, status: 'leave', leave_type: '公假' });
    const onLeave = { user_id: b.id, status: 'leave', gps_flag: 'none', rev: 1, checked_in_at: null, leave_type: '公假' };
    expect((await staff?.next('attendance.updated'))?.data.changed).toEqual(onLeave);
    // Two changes of one student in one batch: the later one is told.
    await override(a.id, { rev: 1, status: 'late' });
    await override(a.id, { rev: 2, status: 'absent' });
    const later = { ...checkedIn, status: 'absent', rev: 3 };
    expect((await staff?.next('attendance.updated'))?.data.changed).toEqual(later);

    staff?.ws.close(1000, 'away');
    const back = (await connect(lc, lc.teacher)).socket;
    back?.send('hello', { last_seq: lastSeq });
    const changed = [await back?.next('attendance.updated'), await back?.next('attendance.updated')].map((m) => m?.data.changed);
    expect(changed).toEqual([onLeave, later]);
  });

  it('a class that checks in together costs its own rows only, and staff who come back get what they missed', async () => {
    const lc = await liveCourse(4);
    const [s1 = lc.teacher, s2 = lc.teacher, s3 = lc.teacher, s4 = lc.teacher] = lc.students;
    const staff = (await connect(lc, lc.teacher)).socket;
    await hello(staff);
    const s = await openSheet(lc);
    const lastSeq = (await staff?.next('attendance.opened'))?.seq ?? 0;
    const rows = () =>
      runInDurableObject(lc.stub, (_i, { storage: { sql } }) => ({
        events: sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM events`).one().n,
        idem: sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM idem`).one().n,
      }));
    const before = await rows();
    for (const u of [s1, s2, s3]) await checkIn(lc, u, s.id);
    const seen = [];
    for (let i = 0; i < 3; i++) seen.push(await staff?.next('attendance.updated'));
    expect(seen.map((m) => (m?.data.changed as { user_id: string }).user_id)).toEqual([s1.id, s2.id, s3.id]);
    expect(seen.map((m) => m?.seq)).toEqual([0, 0, 0]);
    expect(seen[2]?.data.counts).toMatchObject({ on_time: 3, absent: 1 });
    expect(await rows()).toEqual({ ...before, idem: 0 });

    staff?.ws.close(1000, 'away');
    await checkIn(lc, s4, s.id);
    const back = (await connect(lc, lc.teacher)).socket;
    const student = (await connect(lc, s1)).socket;
    for (const socket of [back, student]) socket?.send('hello', { last_seq: lastSeq });
    const changed = [];
    for (let i = 0; i < 4; i++) changed.push(await back?.next('attendance.updated'));
    expect(changed.map((m) => (m?.data.changed as { user_id: string }).user_id)).toEqual([s1.id, s2.id, s3.id, s4.id]);
    expect(changed[0]?.data.counts).toMatchObject({ on_time: 4, absent: 0 });
    expect([...(back?.messages ?? []), ...(student?.messages ?? [])].some((m) => m.type === 'snapshot')).toBe(false);
    await expect(student?.next('attendance.updated', 700)).rejects.toThrow(/timeout/);
  });

  it('a code sheet on the projector arms no rotation alarm (codes come from REST, SDD §10.11)', async () => {
    const lc = await liveCourse(1);
    await openSheet(lc, { code_required: true });
    const proj = (await connect(lc, lc.teacher)).socket;
    proj?.send('hello', {});
    await proj?.next('snapshot');
    proj?.send('view', { mode: 'projector' });
    // A second round trip: the view change has been handled by the time this snapshot arrives.
    proj?.send('hello', {});
    await proj?.next('snapshot');
    // The next alarm is the sheet's own deadline (or a socket expiry), not the next code step.
    const at = await runInDurableObject(lc.stub, (_o, state) => state.storage.getAlarm());
    expect(at === null || at > clock() + 2 * POLICY.ATT_CODE_STEP).toBe(true);
  });

  it('roster changes notify staff (course.changed roster)', async () => {
    const lc = await liveCourse(0);
    const staff = (await connect(lc, lc.teacher)).socket;
    staff?.send('hello', {});
    await staff?.next('snapshot');
    const u = await createUser();
    await call('POST', `/courses/${lc.cid}/members`, { body: { email: u.email }, headers: lc.staffHeaders });
    await staff?.next('course.changed');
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
