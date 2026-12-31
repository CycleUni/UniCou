/** GET /courses/{cid}/attendance/matrix: students x closed sheets, and the files that show the same (T-ATT-06, T-ATT-07). */
import { createExecutionContext, createMessageBatch } from 'cloudflare:test';
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import worker from '../../src/index';
import { parseCsv } from '../../src/lib/csv';
import { call, fakeQueue, testEnv } from '../helpers/app';
import { addMember, bearer, createUser } from '../helpers/fixtures';
import { checkIn, closeAndSettle, type LiveCourse, liveCourse, openSheet } from '../helpers/live';
import { d1 } from '../pg';

interface Matrix {
  in_progress: boolean;
  sheets: { id: string; title: string; mode: string; opened_at: number }[];
  students: ({
    user_id: string;
    display_name: string;
    student_no: string | null;
    seat_no: number | null;
    marks: (string | null)[];
  } & Record<'on_time' | 'late' | 'absent' | 'leave', number> & { attendance_rate: number | null })[];
}

const get = (lc: LiveCourse, headers = lc.staffHeaders) => call('GET', `/courses/${lc.cid}/attendance/matrix`, { headers });
const matrix = async (lc: LiveCourse) => (await get(lc)).json<Matrix>();
const directCsv = async (lc: LiveCourse) =>
  (await call('GET', `/courses/${lc.cid}/attendance/export`, { headers: lc.staffHeaders })).text();

async function jobCsv(lc: LiveCourse): Promise<string> {
  const quiet = testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue });
  const made = await call('POST', `/courses/${lc.cid}/exports`, { body: { kind: 'attendance' }, headers: lc.staffHeaders, env: quiet });
  const { id } = await made.json<{ id: string }>();
  const batch = createMessageBatch('unicou-export', [
    { id: crypto.randomUUID(), timestamp: new Date(), attempts: 1, body: { type: 'export', job_id: id } },
  ]);
  await worker.queue(batch, env, createExecutionContext());
  return (await call('GET', `/exports/${id}/download`, { headers: lc.staffHeaders })).text();
}

const WORDS = {
  'zh-TW': {
    header: ['座號', '學號', '姓名', 'Email'],
    marks: { on_time: '準時', late: '遲到', absent: '未到', leave: '請假' } as Record<string, string>,
    none: '不在名單',
    rate: '出席率（%）',
    leave: '請假（公假）',
    note: '註：進行中或結算中的活動與點名未納入',
  },
  en: {
    header: ['Seat no.', 'Student no.', 'Name', 'Email'],
    marks: { on_time: 'On time', late: 'Late', absent: 'Absent', leave: 'Leave' } as Record<string, string>,
    none: 'Not on roster',
    rate: 'Attendance rate (%)',
    leave: 'Leave (公假)',
    note: 'Note: activities and attendance sheets in progress or being settled are not included',
  },
};

/** Three closed sheets; student 2 joined after the first, 3 audits, 4 was removed. */
async function term() {
  const lc = await liveCourse(2);
  const [a = lc.teacher, b = lc.teacher] = lc.students;
  const first = await openSheet(lc, { title: 'First' });
  await checkIn(lc, a, first.id);
  await closeAndSettle(lc, first.id);
  const [late, auditing, removed] = [await createUser(), await createUser(), await createUser()];
  for (const [i, u] of [late, auditing, removed].entries()) await addMember(lc.cid, u, 'student', i + 3);
  const second = await openSheet(lc, { mode: 'manual', title: 'Second' });
  const patch = (sheet: string, user: string, body: Record<string, unknown>) =>
    call('PATCH', `/attendance/${sheet}/records/${user}`, { body: { rev: 0, ...body }, headers: lc.staffHeaders });
  await patch(second.id, b.id, { status: 'leave', leave_type: '公假' });
  await patch(second.id, late.id, { status: 'late' });
  await patch(second.id, auditing.id, { status: 'on_time' });
  const third = await openSheet(lc, { mode: 'manual', title: 'Third' });
  await call('POST', `/attendance/${third.id}/records:bulk`, { body: { status: 'on_time' }, headers: lc.staffHeaders });
  await d1.prepare(`UPDATE course_members SET auditing = 1 WHERE course_id = ? AND user_id = ?`).bind(lc.cid, auditing.id).run();
  await d1
    .prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`)
    .bind(lc.cid, removed.id)
    .run();
  await d1.prepare(`UPDATE courses SET stats_rev = stats_rev + 1 WHERE id = ?`).bind(lc.cid).run();
  return { lc, a, b, late, sheets: [first, second, third] };
}

describe('the whole class over the whole term', () => {
  it('has the students of the summary, the closed sheets oldest first, and null where a student was not on the roster', async () => {
    const { lc, a, b, late, sheets } = await term();
    const res = await get(lc);
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    const text = await res.clone().text();
    const m = await res.json<Matrix>();
    expect(m.in_progress).toBe(false);
    expect(m.sheets).toEqual(sheets.map((s) => ({ id: s.id, title: s.title, mode: s.mode, opened_at: s.opened_at })));
    expect(m.students.map((s) => [s.user_id, s.seat_no, s.marks, s.on_time, s.late, s.absent, s.leave, s.attendance_rate])).toEqual([
      [a.id, 1, ['on_time', 'absent', 'on_time'], 2, 0, 1, 0, 0.6667],
      [b.id, 2, ['absent', 'leave', 'on_time'], 1, 0, 1, 1, 0.3333],
      // Out of the two sheets since they joined.
      [late.id, 3, [null, 'late', 'on_time'], 1, 1, 0, 0, 1],
    ]);
    const summary = await (
      await call('GET', `/courses/${lc.cid}/attendance/summary`, { headers: lc.staffHeaders })
    ).json<{ results: { user_id: string }[] }>();
    expect(m.students.map(({ marks: _m, ...s }) => s)).toEqual(summary.results);
    // The file has the addresses; the page neither needs nor gets them, nor a reason of leave.
    for (const u of [a, b, late]) expect(text).not.toContain(u.email);
    expect(text).not.toContain('公假');
  });

  it.each(['zh-TW', 'en'] as const)('the files say the same as the table (%s)', async (locale) => {
    const { lc, late } = await term();
    await d1.prepare(`UPDATE users SET locale = ? WHERE id = ?`).bind(locale, lc.teacher.id).run();
    const w = WORDS[locale];
    const m = await matrix(lc);
    const { results: emails } = await d1
      .prepare(`SELECT id, email FROM users WHERE id IN (SELECT user_id FROM course_members WHERE course_id = ?)`)
      .bind(lc.cid)
      .all<{ id: string; email: string }>();
    const text = await directCsv(lc);
    const rows = parseCsv(text);
    expect(rows).toEqual([
      [...w.header, ...m.sheets.map((s) => s.title), ...Object.values(w.marks), w.rate],
      ...m.students.map((s) => [
        String(s.seat_no ?? ''),
        s.student_no ?? '',
        s.display_name,
        emails.find((e) => e.id === s.user_id)?.email,
        ...s.marks.map((x) => (x === null ? w.none : x === 'leave' ? w.leave : w.marks[x])),
        ...[s.on_time, s.late, s.absent, s.leave].map(String),
        s.attendance_rate === null ? '' : String(Math.round(s.attendance_rate * 10_000) / 100),
      ]),
    ]);
    expect(rows.find((r) => r[3] === late.email)?.[4]).toBe(w.none);
    expect(await jobCsv(lc)).toBe(text);
  });

  it.each(['zh-TW', 'en'] as const)('both files and the table say when something is still in progress (%s)', async (locale) => {
    const lc = await liveCourse(1);
    await d1.prepare(`UPDATE users SET locale = ? WHERE id = ?`).bind(locale, lc.teacher.id).run();
    // Read before, so that a stored answer would be found.
    expect(await matrix(lc)).toMatchObject({ in_progress: false, sheets: [] });
    expect(parseCsv(await directCsv(lc))[0]?.[0]).toBe(WORDS[locale].header[0]);
    const s = await openSheet(lc);
    expect(await matrix(lc)).toMatchObject({ in_progress: true, sheets: [] });
    const text = await directCsv(lc);
    expect(parseCsv(text)[0]).toEqual([WORDS[locale].note]);
    expect(await jobCsv(lc)).toBe(text);
    await closeAndSettle(lc, s.id);
    expect(await matrix(lc)).toMatchObject({ in_progress: false, sheets: [{ id: s.id }] });
    expect(parseCsv(await directCsv(lc))[0]?.[0]).toBe(WORDS[locale].header[0]);
  });

  it('the attendance rate is the same everywhere, and leaves out the sheets from before a student joined', async () => {
    const { lc, a, b, late } = await term();
    const newcomer = await createUser();
    await addMember(lc.cid, newcomer, 'student', 9);
    await d1.prepare(`UPDATE courses SET stats_rev = stats_rev + 1 WHERE id = ?`).bind(lc.cid).run();
    type Rates = { results: { user_id: string; attendance_rate: number | null }[] };
    const read = async <T>(path: string, headers = lc.staffHeaders) =>
      (await call('GET', `/courses/${lc.cid}${path}`, { headers })).json<T>();
    const [m, summary, stats] = [await matrix(lc), await read<Rates>('/attendance/summary'), await read<Rates>('/stats/summary')];
    // On leave counts as not there; nobody took attendance since the newcomer came, so there is no rate.
    const expected = new Map<string, number | null>([
      [a.id, 0.6667],
      [b.id, 0.3333],
      [late.id, 1],
      [newcomer.id, null],
    ]);
    for (const rows of [m.students, summary.results, stats.results])
      expect(new Map(rows.map((r) => [r.user_id, r.attendance_rate]))).toEqual(expected);
    for (const u of [a, b, late, newcomer]) {
      const h = await bearer(u);
      const own = await read<{ attendance_rate: number | null }>('/me/stats', h);
      const mine = await read<{ summary: { closed_sessions: number; attendance_rate: number | null } }>('/me/attendance', h);
      expect(own.attendance_rate).toBe(expected.get(u.id));
      expect(mine.summary).toMatchObject({ closed_sessions: 3, attendance_rate: expected.get(u.id) });
    }
    expect(parseCsv(await directCsv(lc)).map((r) => r.at(-1))).toEqual(['出席率（%）', '66.67', '33.33', '100', '']);
  });

  it('who joins while a sheet is open counts on it only when they checked in', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    const [came, silent] = [await createUser(), await createUser()];
    for (const [i, u] of [came, silent].entries()) await addMember(lc.cid, u, 'student', i + 2);
    await checkIn(lc, came, s.id);
    await closeAndSettle(lc, s.id);
    const m = await matrix(lc);
    expect(m.students.map((x) => [x.user_id, x.marks, x.attendance_rate])).toEqual([
      [lc.students[0]?.id, ['absent'], 0],
      [came.id, ['on_time'], 1],
      [silent.id, [null], null],
    ]);
  });

  it('is stored per version of the statistics, and is staff-only', async () => {
    const lc = await liveCourse(1);
    const [student = lc.teacher] = lc.students;
    const s = await openSheet(lc, { mode: 'manual' });
    expect((await get(lc)).headers.get('X-Edge-Cache')).toBe('miss');
    expect((await get(lc)).headers.get('X-Edge-Cache')).toBe('hit');
    await call('POST', `/attendance/${s.id}/records:bulk`, { body: { status: 'on_time' }, headers: lc.staffHeaders });
    const fresh = await get(lc);
    expect(fresh.headers.get('X-Edge-Cache')).toBe('miss');
    expect((await fresh.json<Matrix>()).students[0]?.marks).toEqual(['on_time']);
    expect((await get(lc, await bearer(student))).status).toBe(403);
    expect((await get(lc, await bearer(await createUser({ role: 'teacher' })))).status).toBe(404);
    expect((await get(lc, {})).status).toBe(401);
  });
});
