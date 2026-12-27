/**
 * Reads that ride the sign-in check (SDD §22.77) are made before the caller's role is known: who is refused, with what and in which
 * order must be as if the read came after the checks.
 */
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { getAttendance, updateAttendance } from '../../src/services/attendance/attendance';
import { d1 } from '../pg';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';
import { liveCourse, uploadFile, type LiveCourse } from '../helpers/live';

const PNG = Uint8Array.from(atob('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='), (c) =>
  c.charCodeAt(0),
);
const picture = (lc: LiveCourse) => uploadFile(lc, lc.teacher, 'item_media', PNG, 'image/png', 'a.png');
const MANUAL = { mode: 'manual', on_time_min: 5, late_min: 5, record_late: true, code_required: false };

const answer = async (res: Response) => (res.status < 400 ? String(res.status) : `${res.status} ${await errCode(res)}`);

describe('staff lists', () => {
  it('anonymous 401, outsider 404, student 403 before a bad query, staff 400 on it, a deleted course 404', async () => {
    const lc = await liveCourse(1);
    const [student = lc.teacher] = lc.students;
    const [asStudent, asOutsider] = [await bearer(student), await bearer(await createUser({ role: 'teacher' }))];
    const sheet = await (
      await call('POST', `/courses/${lc.cid}/attendance`, { headers: lc.staffHeaders, body: MANUAL })
    ).json<{ id: string }>();
    const withQuery = [`/courses/${lc.cid}/members`, `/courses/${lc.cid}/attendance`, `/attendance/${sheet.id}/records`];
    const plain = [
      `/attendance/${sheet.id}`,
      `/attendance/${sheet.id}/locations`,
      `/courses/${lc.cid}/attendance-schedules`,
      `/courses/${lc.cid}/roster-list`,
      `/courses/${lc.cid}/roster-freeze`,
    ];
    for (const path of [...withQuery, ...plain]) {
      const got = {
        anonymous: await answer(await call('GET', path)),
        outsider: await answer(await call('GET', path, { headers: asOutsider })),
        student: await answer(await call('GET', path, { headers: asStudent })),
        staff: await answer(await call('GET', path, { headers: lc.staffHeaders })),
      };
      expect.soft({ path, ...got }).toEqual({
        path,
        anonymous: '401 common.errUnauthorized',
        outsider: '404 common.errNotFound',
        student: '403 common.errForbidden',
        staff: '200',
      });
    }
    for (const path of withQuery) {
      const bad = `${path}?limit=0`;
      expect.soft(await answer(await call('GET', bad, { headers: asOutsider }))).toBe('404 common.errNotFound');
      expect.soft(await answer(await call('GET', bad, { headers: asStudent }))).toBe('403 common.errForbidden');
      expect.soft(await answer(await call('GET', bad, { headers: lc.staffHeaders }))).toBe('400 common.errValidation');
    }
    expect
      .soft(await answer(await call('GET', '/courses/not-a-uuid/members', { headers: lc.staffHeaders })))
      .toBe('404 common.errNotFound');
    await d1.prepare('UPDATE courses SET deleted_at = 1 WHERE id = ?').bind(lc.cid).run();
    for (const path of [...withQuery, ...plain, `/courses/${lc.cid}/groups`])
      expect.soft({ path, got: await answer(await call('GET', path, { headers: lc.staffHeaders })) }).toEqual({
        path,
        got: '404 common.errNotFound',
      });
  });

  it('groups: a student sees only their own group, no student numbers and nobody ungrouped; staff see all', async () => {
    const lc = await liveCourse(3);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    await d1.prepare(`UPDATE course_members SET student_no = 'S1' WHERE course_id = ? AND user_id = ?`).bind(lc.cid, a.id).run();
    for (const u of [a, b])
      await call('POST', `/courses/${lc.cid}/groups`, {
        headers: lc.staffHeaders,
        body: { name: `G ${u.id.slice(-8)}`, user_ids: [u.id] },
      });
    type Groups = { groups: { members: { user_id: string; student_no: string | null }[] }[]; ungrouped: unknown[] | null };
    const read = async (headers: Record<string, string>) => (await call('GET', `/courses/${lc.cid}/groups`, { headers })).json<Groups>();
    const mine = await read(await bearer(a));
    expect(mine.groups.map((g) => g.members.map((m) => [m.user_id, m.student_no]))).toEqual([[[a.id, null]]]);
    expect(mine.ungrouped).toBeNull();
    const all = await read(lc.staffHeaders);
    expect(all.groups).toHaveLength(2);
    expect(all.groups.flatMap((g) => g.members.map((m) => m.student_no)).sort()).toEqual(['S1', null]);
    expect(all.ungrouped).toHaveLength(1);
    expect(await answer(await call('GET', `/courses/${lc.cid}/groups`, { headers: await bearer(await createUser()) }))).toBe(
      '404 common.errNotFound',
    );
  });
});

describe('a new sheet', () => {
  const create = async (cid: string, headers: Record<string, string>, body: Record<string, unknown>) =>
    answer(await call('POST', `/courses/${cid}/attendance`, { headers, body }));

  it('refuses in order: role, archived, body, window, another open sheet; the settings given are remembered even then', async () => {
    const lc = await liveCourse(1);
    const [student = lc.teacher] = lc.students;
    const quick = { mode: 'quick', on_time_min: 5, late_min: 5 };
    const bad = { mode: 'nonsense' };
    // Too long together with the late minutes the teacher chose before, which only the stored row tells.
    const tooLong = { mode: 'quick', on_time_min: POLICY.ATT_WINDOW_MAX_MIN };
    const asOutsider = await bearer(await createUser({ role: 'teacher' }));
    expect(await create(lc.cid, {}, quick)).toBe('401 common.errUnauthorized');
    expect(await create(lc.cid, lc.staffHeaders, quick)).toBe('201');
    const stored = () =>
      d1.prepare('SELECT attendance_defaults_json AS j FROM users WHERE id = ?').bind(lc.teacher.id).first<{ j: string | null }>();
    expect((await stored())?.j).toBe('{"late_min":5,"on_time_min":5}');
    // From here on a sheet is open.
    expect(await create(lc.cid, asOutsider, bad)).toBe('404 common.errNotFound');
    expect(await create(lc.cid, await bearer(student), bad)).toBe('403 common.errForbidden');
    expect(await create(lc.cid, lc.staffHeaders, bad)).toBe('400 common.errValidation');
    expect(await create(lc.cid, lc.staffHeaders, tooLong)).toBe('400 common.errValidation');
    expect((await stored())?.j).toBe('{"late_min":5,"on_time_min":5}');
    expect(await create(lc.cid, lc.staffHeaders, { ...quick, late_min: 9 })).toBe('409 attendance.errAnotherOpen');
    expect((await stored())?.j).toBe('{"late_min":9,"on_time_min":5}');
    // A manual sheet, or one that waits, does not mind the open one.
    expect(await create(lc.cid, lc.staffHeaders, MANUAL)).toBe('201');
    expect(await create(lc.cid, lc.staffHeaders, { ...quick, open: false })).toBe('201');
    await d1.prepare('UPDATE courses SET archived_at = 1 WHERE id = ?').bind(lc.cid).run();
    expect(await create(lc.cid, lc.staffHeaders, bad)).toBe('409 courses.errArchived');
  });

  it('a switch set from a row read before an edit leaves the edit alone; a settings change from it is a conflict', async () => {
    const lc = await liveCourse(0);
    const made = await call('POST', `/courses/${lc.cid}/attendance`, { headers: lc.staffHeaders, body: { mode: 'quick', open: false } });
    const { id } = await made.json<{ id: string }>();
    const stale = (await getAttendance(testEnv(), id)) ?? undefined;
    const edit = { rev: 0, title: 'New title', on_time_min: 7, late_min: 8 };
    expect((await call('PATCH', `/attendance/${id}`, { headers: lc.staffHeaders, body: edit })).status).toBe(200);
    expect(await updateAttendance(testEnv(), id, { show_on_home: false }, stale)).toMatchObject({
      title: 'New title',
      on_time_min: 7,
      late_min: 8,
      show_on_home: false,
      rev: 2,
    });
    await expect(updateAttendance(testEnv(), id, { rev: 0, title: 'Old' }, stale)).rejects.toMatchObject({
      code: 'common.errConflict',
      extra: { current_rev: 2 },
    });
  });

  it('one record: 404 for a student who is not on the sheet and for a deleted sheet, after the role', async () => {
    const lc = await liveCourse(1);
    const [student = lc.teacher] = lc.students;
    const made = await call('POST', `/courses/${lc.cid}/attendance`, { headers: lc.staffHeaders, body: MANUAL });
    const { id } = await made.json<{ id: string }>();
    const read = async (uid: string, headers = lc.staffHeaders) =>
      answer(await call('GET', `/attendance/${id}/records/${uid}`, { headers }));
    expect(await read(student.id)).toBe('200');
    expect(await read(crypto.randomUUID())).toBe('404 common.errNotFound');
    expect(await read(crypto.randomUUID(), await bearer(student))).toBe('403 common.errForbidden');
    expect((await call('DELETE', `/attendance/${id}`, { headers: lc.staffHeaders })).status).toBe(204);
    expect(await read(student.id)).toBe('404 common.errNotFound');
  });
});

describe('group and schedule writes', () => {
  it('the course comes from the path: outsider 404, student 403, a deleted group or another id 404', async () => {
    const lc = await liveCourse(1);
    const [student = lc.teacher] = lc.students;
    const [asStudent, asOutsider] = [await bearer(student), await bearer(await createUser({ role: 'teacher' }))];
    const g = await (
      await call('POST', `/courses/${lc.cid}/groups`, { headers: lc.staffHeaders, body: { name: 'G', user_ids: [] } })
    ).json<{ id: string }>();
    const day = (n: number) => new Date(Date.now() + (366 + n) * 86_400_000).toISOString().slice(0, 10);
    const s = await (
      await call('POST', `/courses/${lc.cid}/attendance-schedules`, {
        headers: lc.staffHeaders,
        body: {
          mode: 'quick',
          start_date: day(1),
          end_date: day(7),
          weekdays: [0, 1, 2, 3, 4, 5, 6],
          time_of_day: '09:00',
          timezone: 'Asia/Taipei',
          on_time_min: 5,
          late_min: 5,
        },
      })
    ).json<{ id: string }>();
    for (const [path, body] of [
      [`/groups/${g.id}`, { name: 'H' }],
      [`/attendance-schedules/${s.id}`, { auto_open: true }],
    ] as const) {
      expect.soft(await answer(await call('PATCH', path, { body }))).toBe('401 common.errUnauthorized');
      expect.soft(await answer(await call('PATCH', path, { headers: asOutsider, body }))).toBe('404 common.errNotFound');
      expect.soft(await answer(await call('PATCH', path, { headers: asStudent, body }))).toBe('403 common.errForbidden');
      expect.soft(await answer(await call('PATCH', path, { headers: lc.staffHeaders, body }))).toBe('200');
      expect.soft((await call('DELETE', path, { headers: lc.staffHeaders })).status).toBeLessThan(300);
      expect.soft(await answer(await call('PATCH', path, { headers: lc.staffHeaders, body }))).toBe('404 common.errNotFound');
    }
  });
});

describe('download-url', () => {
  const ask = async (fid: string, headers?: Record<string, string>) =>
    answer(await call('POST', `/uploads/${fid}/download-url`, headers === undefined ? {} : { headers }));
  const GONE = '404 upload.errNotAvailable';

  it('refuses in the same way whatever is missing: the file, the course, the membership, the owner', async () => {
    const [lc, other] = [await liveCourse(2), await liveCourse(1)];
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const [asA, asB] = [await bearer(a), await bearer(b)];
    const fid = await picture(lc);
    expect(await ask(fid)).toBe('401 common.errUnauthorized');
    expect(await ask('not-a-uuid', asA)).toBe('404 common.errNotFound');
    expect(await ask(crypto.randomUUID(), asA)).toBe(GONE);
    expect(await ask(fid, asA)).toBe('200');
    expect(await ask(fid, lc.staffHeaders)).toBe('200');
    expect(await ask(fid, other.staffHeaders)).toBe(GONE);
    expect(await ask(fid, await bearer(other.students[0] ?? other.teacher))).toBe(GONE);

    const homework = await uploadFile(lc, a, 'assignment_submission');
    expect(await ask(homework, asA)).toBe('200');
    expect(await ask(homework, asB)).toBe(GONE);
    expect(await ask(homework, lc.staffHeaders)).toBe('200');

    const set = (q: string, ...v: unknown[]) =>
      d1
        .prepare(q)
        .bind(...v)
        .run();
    for (const status of ['pending', 'orphaned', 'expired']) {
      await set(
        `UPDATE files SET status = ?, committed_at = CASE WHEN ? = 'pending' THEN NULL ELSE 1 END WHERE id = ?`,
        status,
        status,
        fid,
      );
      expect.soft({ status, got: await ask(fid, lc.staffHeaders) }).toEqual({ status, got: GONE });
    }
    await set(`UPDATE files SET status = 'committed', committed_at = 1 WHERE id = ?`, fid);
    await set('UPDATE courses SET visible_to_students = 0 WHERE id = ?', lc.cid);
    expect(await ask(fid, asA)).toBe(GONE);
    expect(await ask(fid, lc.staffHeaders)).toBe('200');
    await set('UPDATE courses SET visible_to_students = 1 WHERE id = ?', lc.cid);
    await set(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`, lc.cid, a.id);
    expect(await ask(fid, asA)).toBe(GONE);
    await set('UPDATE courses SET deleted_at = 1 WHERE id = ?', lc.cid);
    expect(await ask(fid, lc.staffHeaders)).toBe(GONE);
  });
});
