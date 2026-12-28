import { d1 } from '../pg';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { now } from '../../src/lib/time';
import { call, errCode } from '../helpers/app';
import { bearer, createCourse } from '../helpers/fixtures';
import { advance, checkIn, closeAndSettle, d1Records, d1Sheet, drainAlarms, liveCourse, openSheet, unitPhase } from '../helpers/live';

describe('create / open / close (T-ATT-01, T-ATT-03)', () => {
  it('quick sheet opens immediately, whole class starts absent (rev 0), D1 says open', async () => {
    const lc = await liveCourse(3);
    const s = await openSheet(lc);
    expect(s).toMatchObject({ mode: 'quick', status: 'open', on_time_min: 3, late_min: 5 });
    expect(s.closes_at).toBe((s.opened_at as number) + 8 * 60_000);
    expect((await d1Records(s.id)).map((r) => [r.status, r.rev])).toEqual([
      ['absent', 0],
      ['absent', 0],
      ['absent', 0],
    ]);
    expect(await unitPhase(lc.stub, s.id)).toBe('open');
    const cs = await d1
      .prepare(`SELECT class_session_id FROM attendance_sessions WHERE id = ?`)
      .bind(s.id)
      .first<{ class_session_id: string | null }>();
    expect(cs?.class_session_id).not.toBeNull();
  });

  it('a sheet without a title is named by the time in the region of the course, opened or not', async () => {
    const lc = await liveCourse(1);
    const named = async (body: Record<string, unknown>) => (await openSheet(lc, body)).title as string;
    const clock = (hours: number) => new Date(now() + hours * 3_600_000).toISOString().slice(0, 13).replace('T', ' ');
    const before = clock(8);
    const taipei = await named({ mode: 'manual' });
    expect([before, clock(8)]).toContain(taipei.slice(0, 13));
    expect(taipei).toMatch(/^\d{4}-\d\d-\d\d \d\d:\d\d$/);
    await d1.prepare(`UPDATE courses SET term_region = 'jp' WHERE id = ?`).bind(lc.cid).run();
    for (const body of [{ mode: 'manual' }, { open: false }, {}]) {
      const from = clock(9);
      const title = await named(body);
      expect([from, clock(9)]).toContain(title.slice(0, 13));
    }
    expect(await named({ mode: 'manual', title: '期中' })).toBe('期中');
  });

  it('manual sheets are closed on creation and editable in D1 straight away (T-ATT-02)', async () => {
    const lc = await liveCourse(2);
    const s = await openSheet(lc, { mode: 'manual' });
    expect(s.status).toBe('closed');
    const st = lc.students[0]?.id ?? '';
    const res = await call('PATCH', `/attendance/${s.id}/records/${st}`, { body: { rev: 0, status: 'on_time' }, headers: lc.staffHeaders });
    expect(res.status).toBe(200);
    expect((await d1Records(s.id)).find((r) => r.user_id === st)).toMatchObject({ status: 'on_time', rev: 1, source: 'staff' });
  });

  it('only one live sheet per course (A-10)', async () => {
    const lc = await liveCourse(1);
    await openSheet(lc);
    const res = await call('POST', `/courses/${lc.cid}/attendance`, { body: { mode: 'quick' }, headers: lc.staffHeaders });
    expect(await errCode(res)).toBe('attendance.errAnotherOpen');
  });

  it('a scheduled sheet can be edited (rev-locked) and opened later; open is idempotent', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc, { open: false });
    expect(s.status).toBe('scheduled');
    const edit = await call('PATCH', `/attendance/${s.id}`, { body: { rev: 0, on_time_min: 1, late_min: 2 }, headers: lc.staffHeaders });
    expect(await edit.json()).toMatchObject({ on_time_min: 1, late_min: 2, rev: 1 });
    expect((await call('PATCH', `/attendance/${s.id}`, { body: { rev: 0, title: 'x' }, headers: lc.staffHeaders })).status).toBe(409);
    expect((await call('POST', `/attendance/${s.id}/open`, { headers: lc.staffHeaders })).status).toBe(200);
    expect((await call('POST', `/attendance/${s.id}/open`, { headers: lc.staffHeaders })).status).toBe(200);
    expect(await errCode(await call('PATCH', `/attendance/${s.id}`, { body: { rev: 1, title: 'x' }, headers: lc.staffHeaders }))).toBe(
      'attendance.errNotEditable',
    );
  });

  it('show_on_home: default true, set on create, readable via GET and toggled by PATCH in any status', async () => {
    const lc = await liveCourse(1);
    const h = lc.staffHeaders;
    const hidden = await openSheet(lc, { show_on_home: false });
    expect(hidden).toMatchObject({ status: 'open', show_on_home: false });
    const got = await call('GET', `/attendance/${hidden.id}`, { headers: h });
    expect(got.status).toBe(200);
    expect(await got.json()).toMatchObject({ id: hidden.id, status: 'open', show_on_home: false, rev: 0 });
    // While open: the switch alone, with or without rev; settings stay locked.
    const on = await call('PATCH', `/attendance/${hidden.id}`, { body: { show_on_home: true }, headers: h });
    expect(await on.json()).toMatchObject({ status: 'open', show_on_home: true, rev: 1 });
    const off = await call('PATCH', `/attendance/${hidden.id}`, { body: { rev: 1, show_on_home: false }, headers: h });
    expect(await off.json()).toMatchObject({ show_on_home: false, rev: 2 });
    expect((await call('PATCH', `/attendance/${hidden.id}`, { body: { rev: 1, show_on_home: true }, headers: h })).status).toBe(409);
    expect(
      await errCode(await call('PATCH', `/attendance/${hidden.id}`, { body: { rev: 2, show_on_home: true, title: 'x' }, headers: h })),
    ).toBe('attendance.errNotEditable');
    // Settings without rev, or an empty body → 400.
    expect((await call('PATCH', `/attendance/${hidden.id}`, { body: { title: 'x' }, headers: h })).status).toBe(400);
    expect((await call('PATCH', `/attendance/${hidden.id}`, { body: { rev: 2 }, headers: h })).status).toBe(400);
    // Closed sheets too.
    await closeAndSettle(lc, hidden.id);
    const closed = await call('PATCH', `/attendance/${hidden.id}`, { body: { show_on_home: true }, headers: h });
    expect(await closed.json()).toMatchObject({ status: 'closed', show_on_home: true });
    expect((await openSheet(lc, { mode: 'manual' })).show_on_home).toBe(true);
    // Students cannot read or toggle.
    const st = await bearer(lc.students[0] ?? lc.teacher);
    expect((await call('GET', `/attendance/${hidden.id}`, { headers: st })).status).toBe(403);
    expect((await call('PATCH', `/attendance/${hidden.id}`, { body: { show_on_home: false }, headers: st })).status).toBe(403);
  });

  it("show_on_home: the teacher's last choice becomes the default in all their courses", async () => {
    const lc = await liveCourse(1);
    const h = lc.staffHeaders;
    const me = async () =>
      (await (await call('GET', '/me', { headers: h })).json<{ attendance_show_on_home: boolean }>()).attendance_show_on_home;
    expect(await me()).toBe(true);
    const first = await openSheet(lc, { show_on_home: false });
    expect(await me()).toBe(false);
    await closeAndSettle(lc, first.id);
    // Another course of the same teacher, no explicit value: starts hidden.
    const other = await createCourse(lc.teacher);
    const res = await call('POST', `/courses/${other}/attendance`, { body: { mode: 'manual' }, headers: h });
    expect((await res.json<{ show_on_home: boolean }>()).show_on_home).toBe(false);
    // Toggling an existing sheet updates the default too.
    await call('PATCH', `/attendance/${first.id}`, { body: { show_on_home: true }, headers: h });
    expect(await me()).toBe(true);
  });

  it("timing and the code: the teacher's last choice is what the next sheet starts from, in every course (SDD §11.2)", async () => {
    const lc = await liveCourse(1);
    const h = lc.staffHeaders;
    type Defaults = { on_time_min: number; late_min: number; record_late: boolean; code_required: boolean };
    const me = async () => (await (await call('GET', '/me', { headers: h })).json<{ attendance_defaults: Defaults }>()).attendance_defaults;
    expect(await me()).toEqual({ on_time_min: 3, late_min: 5, record_late: true, code_required: false });
    const first = await openSheet(lc, { on_time_min: 10, late_min: 15, record_late: false, code_required: true });
    expect(first).toMatchObject({ on_time_min: 10, late_min: 15, record_late: false, code_required: true });
    expect(await me()).toEqual({ on_time_min: 10, late_min: 15, record_late: false, code_required: true });
    await closeAndSettle(lc, first.id);
    // Another course, nothing given: every setting is the last choice.
    const other = await createCourse(lc.teacher);
    const res = await call('POST', `/courses/${other}/attendance`, { body: { mode: 'quick' }, headers: h });
    expect(await res.json()).toMatchObject({ on_time_min: 10, late_min: 15, record_late: false, code_required: true });
  });

  it('a partial choice merges with the remembered one; an unchanged choice writes nothing', async () => {
    const lc = await liveCourse(0);
    const h = lc.staffHeaders;
    const read = () =>
      d1.prepare(`SELECT attendance_defaults_json AS j FROM users WHERE id = ?`).bind(lc.teacher.id).first<{ j: string | null }>();
    expect((await read())?.j).toBeNull();
    const a = await openSheet(lc, { open: false, late_min: 20 });
    expect(a).toMatchObject({ on_time_min: 3, late_min: 20 });
    expect((await read())?.j).toBe('{"late_min":20}');
    const b = await openSheet(lc, { open: false, on_time_min: 7 });
    expect(b).toMatchObject({ on_time_min: 7, late_min: 20 });
    expect((await read())?.j).toBe('{"late_min":20,"on_time_min":7}');
    // A merged window past the maximum is the same 422 as a body that said so.
    const tooLong = await call('POST', `/courses/${lc.cid}/attendance`, {
      body: { mode: 'quick', open: false, on_time_min: POLICY.ATT_WINDOW_MAX_MIN },
      headers: h,
    });
    expect(await tooLong.json()).toMatchObject({
      error: { code: 'common.errValidation', fields: { late_min: 'attendance.validation.windowRange' } },
    });
    expect((await read())?.j).toBe('{"late_min":20,"on_time_min":7}');
  });

  it("manual sheets use the body's values but do not change the remembered ones", async () => {
    const lc = await liveCourse(0);
    await openSheet(lc, { open: false, on_time_min: 4, late_min: 6 });
    await openSheet(lc, { mode: 'manual', on_time_min: 1, late_min: 1, code_required: true });
    const me = await (await call('GET', '/me', { headers: lc.staffHeaders })).json<{ attendance_defaults: Record<string, unknown> }>();
    expect(me.attendance_defaults).toMatchObject({ on_time_min: 4, late_min: 6, code_required: false });
  });

  it('close → closing → … → closed with record_count, and close is idempotent', async () => {
    const lc = await liveCourse(3);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await checkIn(lc, lc.students[1] ?? lc.teacher, s.id);
    const closed = await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    expect(await closed.json()).toMatchObject({ status: 'closing' });
    expect((await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 2, close_reason: 'manual' });
    expect((await d1Records(s.id)).filter((r) => r.status === 'on_time')).toHaveLength(2);
    expect(await (await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders })).json()).toMatchObject({
      status: 'closed',
    });
  });

  it('students cannot manage sheets; staff cannot check in', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    const sh = await bearer(lc.students[0] ?? lc.teacher);
    expect((await call('POST', `/courses/${lc.cid}/attendance`, { body: { mode: 'quick' }, headers: sh })).status).toBe(403);
    expect((await call('POST', `/attendance/${s.id}/close`, { headers: sh })).status).toBe(403);
    expect(
      (await call('POST', `/attendance/${s.id}/check-in`, { headers: { ...lc.staffHeaders, 'Idempotency-Key': crypto.randomUUID() } }))
        .status,
    ).toBe(403);
  });
});

describe('check-in (S-ATT-01, C-SYS-03)', () => {
  it('requires an Idempotency-Key; replay returns the first result with Idempotent-Replayed', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const s = await openSheet(lc);
    const noKey = await call('POST', `/attendance/${s.id}/check-in`, { headers: await bearer(st) });
    expect(await errCode(noKey)).toBe('common.errIdempotencyRequired');
    const key = crypto.randomUUID();
    const first = await checkIn(lc, st, s.id, {}, key);
    expect(first.status).toBe(200);
    const body = await first.json<{ status: string; checked_in_at: number }>();
    expect(body.status).toBe('on_time');
    const again = await checkIn(lc, st, s.id, {}, key);
    expect(again.headers.get('Idempotent-Replayed')).toBe('true');
    expect(await again.json()).toEqual(body);
    const mismatch = await checkIn(lc, st, s.id, { device_id: 'other' }, key);
    expect(await errCode(mismatch)).toBe('common.errIdempotencyMismatch');
  });

  it('the retry is still answered after a staff change and after the close; a second check-in changes nothing', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const s = await openSheet(lc);
    const key = crypto.randomUUID();
    const body = await (await checkIn(lc, st, s.id, {}, key)).json();
    const res = await call('PATCH', `/attendance/${s.id}/records/${st.id}`, { body: { rev: 1, status: 'late' }, headers: lc.staffHeaders });
    expect(res.status).toBe(200);
    expect(JSON.stringify(await res.json())).not.toContain(key);
    expect(await (await checkIn(lc, st, s.id, {}, key)).json()).toEqual(body);
    expect(await (await checkIn(lc, st, s.id)).json()).toMatchObject({ status: 'late' });
    const records = await call('GET', `/attendance/${s.id}/records`, { headers: lc.staffHeaders });
    expect(await records.text()).not.toContain(key);
    await closeAndSettle(lc, s.id);
    expect(await (await checkIn(lc, st, s.id, {}, key)).json()).toEqual(body);
    expect(await errCode(await checkIn(lc, st, s.id))).toBe('attendance.errClosed');
  });

  it('on_time until on_time_until (inclusive), late afterwards, closed after closes_at + grace', async () => {
    const lc = await liveCourse(3);
    const s = await openSheet(lc, { on_time_min: 1, late_min: 1 });
    const [a, b, c] = lc.students;
    advance(60_000); // exactly on_time_until
    expect(await (await checkIn(lc, a ?? lc.teacher, s.id)).json()).toMatchObject({ status: 'on_time' });
    advance(1);
    expect(await (await checkIn(lc, b ?? lc.teacher, s.id)).json()).toMatchObject({ status: 'late' });
    advance(60_000 + POLICY.LIVE_SUBMIT_GRACE_MS + 1);
    expect(await errCode(await checkIn(lc, c ?? lc.teacher, s.id))).toBe('attendance.errClosed');
  });

  it('record_late=0 counts everyone in the window as on time', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc, { on_time_min: 1, late_min: 5, record_late: false });
    // The App counts down to the end of "on time": here that is the end of the sheet, for the class and for the teacher.
    const student = lc.students[0] ?? lc.teacher;
    const live = await call('GET', `/courses/${lc.cid}/live`, { headers: await bearer(student) });
    expect(await live.json()).toMatchObject({ attendance: [{ on_time_until: s.closes_at, closes_at: s.closes_at }] });
    const sheet = await call('GET', `/attendance/${s.id}`, { headers: lc.staffHeaders });
    expect(await sheet.json()).toMatchObject({ on_time_until: s.closes_at, closes_at: s.closes_at });
    advance(3 * 60_000);
    expect(await (await checkIn(lc, student, s.id)).json()).toMatchObject({ status: 'on_time' });
  });

  it('a second check-in keeps the first time; D1 is untouched while open', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const s = await openSheet(lc);
    const first = await (await checkIn(lc, st, s.id)).json<{ checked_in_at: number }>();
    advance(30_000);
    const second = await (await checkIn(lc, st, s.id)).json<{ checked_in_at: number }>();
    expect(second.checked_in_at).toBe(first.checked_in_at);
    expect((await d1Records(s.id))[0]).toMatchObject({ status: 'absent', rev: 0 });
  });

  it('check-in on a scheduled or closed sheet is attendance.errClosed', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const s = await openSheet(lc, { open: false });
    expect(await errCode(await checkIn(lc, st, s.id))).toBe('attendance.errClosed');
    await call('POST', `/attendance/${s.id}/open`, { headers: lc.staffHeaders });
    await closeAndSettle(lc, s.id);
    expect(await errCode(await checkIn(lc, st, s.id))).toBe('attendance.errClosed');
  });
});

describe('overrides and leave (T-ATT-05)', () => {
  it('while open: goes through the DO with rev locking; settling → 409; closed → D1 + stats_rev', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    const s = await openSheet(lc);
    const ok = await call('PATCH', `/attendance/${s.id}/records/${a?.id ?? ''}`, {
      body: { rev: 0, status: 'leave', leave_type: '公假' },
      headers: lc.staffHeaders,
    });
    expect(ok.status).toBe(200);
    expect(await ok.json()).toMatchObject({ status: 'leave', leave_type: '公假', rev: 1, source_of_truth: 'live' });
    const stale = await call('PATCH', `/attendance/${s.id}/records/${a?.id ?? ''}`, {
      body: { rev: 0, status: 'late' },
      headers: lc.staffHeaders,
    });
    expect(await stale.json()).toMatchObject({ error: { code: 'common.errConflict', current_rev: 1 } });

    // live read overlays the DO record on the D1 page
    const page = await (
      await call('GET', `/attendance/${s.id}/records`, { headers: lc.staffHeaders })
    ).json<{ source: string; results: { user_id: string; status: string }[] }>();
    expect(page.source).toBe('live');
    expect(page.results.find((r) => r.user_id === a?.id)?.status).toBe('leave');

    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    expect(
      await errCode(
        await call('PATCH', `/attendance/${s.id}/records/${b?.id ?? ''}`, { body: { rev: 0, status: 'late' }, headers: lc.staffHeaders }),
      ),
    ).toBe('attendance.errSettling');
    await drainAlarms(lc.stub);
    expect((await d1Sheet(s.id))?.status).toBe('closed');

    const before = await d1.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(lc.cid).first<{ stats_rev: number }>();
    const after = await call('PATCH', `/attendance/${s.id}/records/${b?.id ?? ''}`, {
      body: { rev: 0, status: 'late' },
      headers: lc.staffHeaders,
    });
    expect(await after.json()).toMatchObject({ status: 'late', rev: 1, source_of_truth: 'd1' });
    const rev = await d1.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(lc.cid).first<{ stats_rev: number }>();
    expect(rev?.stats_rev).toBe((before?.stats_rev ?? 0) + 1);
  });

  it('cannot delete a live sheet; deleting a scheduled one cancels it', async () => {
    const lc = await liveCourse(1);
    const live = await openSheet(lc);
    expect(await errCode(await call('DELETE', `/attendance/${live.id}`, { headers: lc.staffHeaders }))).toBe('attendance.errSettling');
    await closeAndSettle(lc, live.id);
    const sched = await openSheet(lc, { open: false });
    expect((await call('DELETE', `/attendance/${sched.id}`, { headers: lc.staffHeaders })).status).toBe(204);
    expect((await d1.prepare(`SELECT status FROM attendance_sessions WHERE id = ?`).bind(sched.id).first())?.status).toBe('cancelled');
  });

  it('lists sheets newest first with cursor paging', async () => {
    const lc = await liveCourse(0);
    for (let i = 0; i < 3; i++) await openSheet(lc, { mode: 'manual', title: `S${i}` });
    const p1 = await (
      await call('GET', `/courses/${lc.cid}/attendance?limit=2`, { headers: lc.staffHeaders })
    ).json<{ results: { title: string }[]; next_cursor: string }>();
    expect(p1.results.map((r) => r.title)).toEqual(['S2', 'S1']);
    const p2 = await (
      await call('GET', `/courses/${lc.cid}/attendance?limit=2&cursor=${p1.next_cursor}`, { headers: lc.staffHeaders })
    ).json<{ results: { title: string }[] }>();
    expect(p2.results.map((r) => r.title)).toEqual(['S0']);
  });
});
