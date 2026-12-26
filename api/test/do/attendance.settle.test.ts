import { d1 } from '../pg';
/** SDD §10.3.8: attendance flush semantics — rev ≥ 1 rows override the absent defaults, nothing else changes. */
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { addMember, createUser } from '../helpers/fixtures';
import { checkIn, closeAndSettle, d1Records, d1Sheet, liveCourse, openSheet } from '../helpers/live';

describe('attendance settle', () => {
  it('checked-in rows overwrite defaults; untouched students stay absent rev 0; stats_rev bumps once', async () => {
    const lc = await liveCourse(3);
    const [a, b, c] = lc.students;
    const s = await openSheet(lc);
    await checkIn(lc, a ?? lc.teacher, s.id);
    await call('PATCH', `/attendance/${s.id}/records/${b?.id ?? ''}`, {
      body: { rev: 0, status: 'leave', leave_type: '病假' },
      headers: lc.staffHeaders,
    });
    const before =
      (await d1.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(lc.cid).first<{ stats_rev: number }>())?.stats_rev ?? 0;
    await closeAndSettle(lc, s.id);
    const rows = new Map((await d1Records(s.id)).map((r) => [r.user_id, r]));
    expect(rows.get(a?.id ?? '')).toMatchObject({ status: 'on_time', rev: 1, source: 'self' });
    expect(rows.get(b?.id ?? '')).toMatchObject({ status: 'leave', rev: 1, source: 'staff' });
    expect(rows.get(c?.id ?? '')).toMatchObject({ status: 'absent', rev: 0, source: 'system' });
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 2 });
    const after =
      (await d1.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(lc.cid).first<{ stats_rev: number }>())?.stats_rev ?? 0;
    expect(after).toBe(before + 1);
  });

  it('a student who joined after the sheet was created still gets their check-in flushed', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    const late = await createUser();
    await addMember(lc.cid, late, 'student', 9);
    await checkIn(lc, late, s.id);
    await closeAndSettle(lc, s.id);
    expect((await d1Records(s.id)).find((r) => r.user_id === late.id)).toMatchObject({ status: 'on_time', rev: 1 });
  });

  it('several overrides accumulate rev; the sealed rev sum matches D1', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const s = await openSheet(lc);
    await checkIn(lc, st, s.id);
    await call('PATCH', `/attendance/${s.id}/records/${st.id}`, { body: { rev: 1, status: 'late' }, headers: lc.staffHeaders });
    await call('PATCH', `/attendance/${s.id}/records/${st.id}`, { body: { rev: 2, status: 'on_time' }, headers: lc.staffHeaders });
    await closeAndSettle(lc, s.id);
    expect((await d1Records(s.id))[0]).toMatchObject({ status: 'on_time', rev: 3 });
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 1 });
  });

  it('a check-in after the teacher set the record leaves it as the teacher set it', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const s = await openSheet(lc);
    const set = await call('PATCH', `/attendance/${s.id}/records/${st.id}`, {
      body: { rev: 0, status: 'leave', leave_type: '病假' },
      headers: lc.staffHeaders,
    });
    expect(set.status).toBe(200);
    const res = await checkIn(lc, st, s.id);
    expect([res.status, await res.json()]).toMatchObject([200, { status: 'leave' }]);
    await closeAndSettle(lc, s.id);
    expect(await d1Records(s.id)).toMatchObject([{ user_id: st.id, status: 'leave', rev: 1, source: 'staff' }]);
  });
});
