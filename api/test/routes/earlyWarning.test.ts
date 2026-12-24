import { d1 } from '../pg';
/** Early-warning draft and tutor hand-off sheet (P1-28, SDD §22.60). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer, createUser, addMember } from '../helpers/fixtures';
import { liveCourse, type LiveCourse } from '../helpers/live';

const db = d1;
const DAY = 86_400_000;
const run = (q: string, ...args: unknown[]) =>
  db
    .prepare(q)
    .bind(...args)
    .run();
const rows = async <T>(q: string, ...args: unknown[]) =>
  (
    await db
      .prepare(q)
      .bind(...args)
      .all<T>()
  ).results;

let clock = Date.now() - 40 * DAY;
const tick = () => (clock += 3_600_000);

/** Members joined before every record below. */
const backdate = (lc: LiveCourse) => run(`UPDATE course_members SET created_at = ? WHERE course_id = ?`, Date.now() - 100 * DAY, lc.cid);

async function sheet(lc: LiveCourse, title: string, statuses: string[]) {
  const id = crypto.randomUUID();
  const at = tick();
  await run(
    `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, opened_at, status_changed_at, flushed_at, created_by, created_at)
     VALUES (?, ?, ?, 'quick', 'closed', 5, 10, ?, ?, ?, ?, ?)`,
    id,
    lc.cid,
    title,
    at,
    at,
    at,
    lc.teacher.id,
    at,
  );
  for (const [i, st] of statuses.entries())
    await run(
      `INSERT INTO attendance_records (attendance_id, user_id, status, updated_at) VALUES (?, ?, ?, ?)`,
      id,
      lc.students[i]?.id,
      st,
      at,
    );
  return id;
}

/** A closed one-item question; per student true = right, false = wrong, null = no answer. */
async function question(lc: LiveCourse, title: string, answers: (boolean | null)[], anonymous = false) {
  const id = crypto.randomUUID();
  const item = crypto.randomUUID();
  const at = tick();
  await run(
    `INSERT INTO activities (id, course_id, kind, title, status, anonymous, closed_at, status_changed_at, flushed_at, created_by, created_at, updated_at)
     VALUES (?, ?, 'question', ?, 'closed', ?, ?, ?, ?, ?, ?, ?)`,
    id,
    lc.cid,
    title,
    anonymous ? 1 : 0,
    at,
    at,
    at,
    lc.teacher.id,
    at,
    at,
  );
  await run(`INSERT INTO activity_items (id, activity_id, type) VALUES (?, ?, 'single')`, item, id);
  for (const [i, ok] of answers.entries()) {
    if (ok === null) continue;
    const u = lc.students[i]?.id ?? '';
    const sub = crypto.randomUUID();
    await run(
      `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status, submitted_at) VALUES (?, ?, 1, ?, ?, 'submitted', ?)`,
      sub,
      id,
      `u:${u}`,
      u,
      at,
    );
    await run(
      `INSERT INTO responses (id, submission_id, activity_id, item_id, run_no, respondent_key, user_id, answer_json, is_correct, submitted_at)
       VALUES (?, ?, ?, ?, 1, ?, ?, '{}', ?, ?)`,
      crypto.randomUUID(),
      sub,
      id,
      item,
      `u:${u}`,
      u,
      ok ? 1 : 0,
      at,
    );
  }
  return id;
}

async function overdue(lc: LiveCourse, title: string) {
  const id = crypto.randomUUID();
  await run(
    `INSERT INTO assignments (id, course_id, title, status, due_at, created_by, created_at, updated_at) VALUES (?, ?, ?, 'published', ?, ?, ?, ?)`,
    id,
    lc.cid,
    title,
    Date.now() - DAY,
    lc.teacher.id,
    Date.now() - 10 * DAY,
    Date.now() - 10 * DAY,
  );
  return id;
}

interface Reason {
  rule: string;
  value: number;
  total: number | null;
  record_count: number;
  records: { type: string; id: string; title: string }[];
}
interface Student {
  user_id: string;
  decision: string | null;
  note: string | null;
  reasons: Reason[];
  new_rules: string[];
}
interface Draft {
  enabled: boolean;
  week: number | null;
  counts: { pending: number; confirmed: number; excluded: number };
  students: Student[];
}

async function draft(lc: LiveCourse): Promise<Draft> {
  const res = await call('GET', `/courses/${lc.cid}/early-warning`, { headers: lc.staffHeaders });
  expect(res.status).toBe(200);
  expect(res.headers.get('Cache-Control')).toBe('private, no-store');
  return res.json<Draft>();
}
const id = (lc: LiveCourse, i: number) => lc.students[i]?.id ?? '';
const decide = (lc: LiveCourse, uid: string, body: unknown) =>
  call('PUT', `/courses/${lc.cid}/early-warning/${uid}`, { body, headers: lc.staffHeaders });
const handoff = (lc: LiveCourse) => call('POST', `/courses/${lc.cid}/early-warning/handoff`, { headers: lc.staffHeaders });

interface UnitSpec {
  kind?: 'question' | 'exam';
  /** One entry per question, in order; `draw`: its draw group. */
  items: { draw?: string }[];
  settings?: unknown;
  /** Who was in the answering group when the unit closed; `sender` handed in for all of them. */
  group?: { sender: number; members: number[] };
  /** Student (or the group's sender) → questions answered; true = right, false = wrong, null = no key. */
  answers: Record<number, Record<number, boolean | null>>;
}

/** A closed unit with several questions, draw groups or a group answer. */
async function unit(lc: LiveCourse, title: string, spec: UnitSpec) {
  const aid = crypto.randomUUID();
  const at = tick();
  const gid = spec.group === undefined ? null : crypto.randomUUID();
  await run(
    `INSERT INTO activities (id, course_id, kind, title, status, answer_mode, settings_json, closed_at, status_changed_at, flushed_at, created_by, created_at, updated_at)
     VALUES (?, ?, ?, ?, 'closed', ?, ?, ?, ?, ?, ?, ?, ?)`,
    aid,
    lc.cid,
    spec.kind ?? 'question',
    title,
    gid === null ? 'individual' : 'group',
    JSON.stringify(spec.settings ?? {}),
    at,
    at,
    at,
    lc.teacher.id,
    at,
    at,
  );
  const items: string[] = [];
  for (const [sort, item] of spec.items.entries()) {
    const iid = crypto.randomUUID();
    items.push(iid);
    await run(
      `INSERT INTO activity_items (id, activity_id, type, sort, draw_group) VALUES (?, ?, 'single', ?, ?)`,
      iid,
      aid,
      sort,
      item.draw ?? null,
    );
  }
  for (const m of spec.group?.members ?? [])
    await run(
      `INSERT INTO activity_group_snapshots (activity_id, run_no, group_id, group_name, user_id) VALUES (?, 1, ?, 'G', ?)`,
      aid,
      gid,
      id(lc, m),
    );
  for (const [who, answered] of Object.entries(spec.answers)) {
    const u = id(lc, Number(who));
    const key = gid === null ? `u:${u}` : `g:${gid}`;
    const sub = crypto.randomUUID();
    await run(
      `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, group_id, status, submitted_at) VALUES (?, ?, 1, ?, ?, ?, 'submitted', ?)`,
      sub,
      aid,
      key,
      u,
      gid,
      at,
    );
    for (const [n, ok] of Object.entries(answered))
      await run(
        `INSERT INTO responses (id, submission_id, activity_id, item_id, run_no, respondent_key, user_id, group_id, answer_json, is_correct, submitted_at)
         VALUES (?, ?, ?, ?, 1, ?, ?, ?, '{}', ?, ?)`,
        crypto.randomUUID(),
        sub,
        aid,
        items[Number(n)],
        key,
        u,
        gid,
        ok === null ? null : ok ? 1 : 0,
        at,
      );
  }
  return aid;
}

/** The rule's reason for student `i` in the draft, which must be what deciding about them alone works out too. */
async function bothWays(lc: LiveCourse, i: number, rule: string) {
  const listed = (await draft(lc)).students.find((s) => s.user_id === id(lc, i));
  const res = await decide(lc, id(lc, i), { decision: 'confirmed' });
  if (listed === undefined) expect(await errCode(res)).toBe('earlyWarning.errNotListed');
  else expect((await res.json<Student>()).reasons).toEqual(listed.reasons);
  return listed?.reasons.find((r) => r.rule === rule);
}

/** Student 0 misses two sheets, five questions and an assignment; student 1 answers everything wrong; student 2 is fine. */
async function troubled() {
  const lc = await liveCourse(3);
  await backdate(lc);
  const sheets = [await sheet(lc, '第一週', ['absent', 'on_time', 'on_time']), await sheet(lc, '第二週', ['absent', 'on_time', 'on_time'])];
  const questions: string[] = [];
  for (let i = 1; i <= 5; i++) questions.push(await question(lc, `隨堂題 ${i}`, [null, false, true]));
  const hw = await overdue(lc, '作業一');
  for (const i of [1, 2]) {
    const file = crypto.randomUUID();
    await run(
      `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at)
       VALUES (?, ?, ?, 'answer_image', ?, 'image/png', 1, 'committed', 1, 1)`,
      file,
      id(lc, i),
      lc.cid,
      file,
    );
    await run(
      `INSERT INTO assignment_submissions (assignment_id, user_id, file_id, submitted_at) VALUES (?, ?, ?, ?)`,
      hw,
      id(lc, i),
      file,
      Date.now(),
    );
  }
  return { lc, sheets, questions, hw };
}

describe('GET /courses/:cid/early-warning', () => {
  it('lists who the rules point at, each reason with the records behind it', async () => {
    const { lc, sheets, questions, hw } = await troubled();
    const d = await draft(lc);
    expect(d.enabled).toBe(true);
    expect(d.week).toBeGreaterThanOrEqual(5);
    expect(d.counts).toEqual({ pending: 2, confirmed: 0, excluded: 0 });
    expect(d.students.map((s) => s.user_id)).toEqual([id(lc, 0), id(lc, 1)]);

    const absentee = Object.fromEntries((d.students[0]?.reasons ?? []).map((r) => [r.rule, r]));
    expect(Object.keys(absentee)).toEqual(['consecutive_absence', 'answer_rate', 'overdue_homework']);
    expect(absentee.consecutive_absence?.records.map((r) => r.id)).toEqual([sheets[1], sheets[0]]);
    expect(absentee.answer_rate).toMatchObject({ value: 0, total: 5, record_count: 5 });
    expect(absentee.answer_rate?.records.map((r) => r.id)).toEqual([...questions].reverse());
    expect(absentee.overdue_homework?.records).toMatchObject([{ type: 'assignment', id: hw, title: '作業一' }]);

    expect(d.students[1]?.reasons).toMatchObject([{ rule: 'correct_rate', value: 0, total: 5, record_count: 5 }]);
    expect(d.students[1]?.reasons[0]?.records.map((r) => r.id)).toEqual([...questions].reverse());
  });

  it('answer rate over a drawn exam, a group answer and a partly taken last unit', async () => {
    const lc = await liveCourse(3);
    await backdate(lc);
    // The last five questions: two of the exam (drawn from four), the group question, then the last two of `partly`.
    const partly = await unit(lc, 'partly', { items: [{}, {}, {}], answers: { 0: { 0: null } } });
    const shared = await unit(lc, 'shared', {
      items: [{}],
      group: { sender: 1, members: [0, 1] },
      answers: { 1: { 0: null } },
    });
    const exam = await unit(lc, 'exam', {
      kind: 'exam',
      settings: { draw_groups: [{ key: 'a', title: 'A', pick: 2 }] },
      items: [{ draw: 'a' }, { draw: 'a' }, { draw: 'a' }, { draw: 'a' }],
      answers: { 1: { 1: null, 3: null } },
    });
    // 0: only the group's answer, sent by 1 (their own answer is to a question that is not among the five).
    const first = await bothWays(lc, 0, 'answer_rate');
    expect(first).toMatchObject({ value: 20, total: 5, record_count: 2 });
    expect(first?.records.map((r) => r.id)).toEqual([exam, partly]);
    // 1: both drawn questions and the group's: 3 of 5.
    expect(await bothWays(lc, 1, 'answer_rate')).toBeUndefined();
    const third = await bothWays(lc, 2, 'answer_rate');
    expect(third).toMatchObject({ value: 0, total: 5, record_count: 3 });
    expect(third?.records.map((r) => r.id)).toEqual([exam, shared, partly]);
  });

  it('a wrong group answer counts for every member, not only for who sent it', async () => {
    const lc = await liveCourse(3);
    await backdate(lc);
    const wrong: string[] = [];
    for (let i = 0; i < 4; i++)
      wrong.push(await unit(lc, `w${i}`, { items: [{}], group: { sender: 1, members: [0, 1] }, answers: { 1: { 0: false } } }));
    await unit(lc, 'right', { items: [{}], group: { sender: 1, members: [0, 1] }, answers: { 1: { 0: true } } });
    for (const i of [0, 1]) {
      const r = await bothWays(lc, i, 'correct_rate');
      expect(r).toMatchObject({ value: 20, total: 5, record_count: 4 });
      expect(r?.records.map((x) => x.id)).toEqual([...wrong].reverse());
    }
    expect(await bothWays(lc, 2, 'correct_rate')).toBeUndefined();
  });

  it('never reads anonymous activities', async () => {
    const lc = await liveCourse(1);
    await backdate(lc);
    for (let i = 0; i < 5; i++) await question(lc, 'anon wrong', [false], true);
    for (let i = 0; i < 5; i++) await question(lc, 'anon skipped', [null], true);
    expect(await draft(lc)).toMatchObject({ students: [], week: null });
  });

  it('leaves out auditors and removed students', async () => {
    const { lc } = await troubled();
    await run(`UPDATE course_members SET auditing = 1 WHERE course_id = ? AND user_id = ?`, lc.cid, id(lc, 0));
    await run(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`, lc.cid, id(lc, 1));
    expect((await draft(lc)).students).toEqual([]);
    expect((await decide(lc, id(lc, 0), { decision: 'confirmed' })).status).toBe(404);
    expect((await decide(lc, id(lc, 1), { decision: 'confirmed' })).status).toBe(404);
  });

  it('lists nobody new once the course has switched alerts off', async () => {
    const { lc } = await troubled();
    await run(
      `INSERT INTO alert_settings (course_id, config_json, rev, updated_by, updated_at) VALUES (?, ?, 1, ?, 1)`,
      lc.cid,
      JSON.stringify({
        enabled: false,
        consecutive_absence: { enabled: true, count: 2 },
        absence_rate: { enabled: true, percent: 20, min_sheets: 3 },
        answer_rate: { enabled: true, recent: 5, percent: 50 },
        grade: { enabled: true, below: 60 },
        overdue_homework: { enabled: true, count: 1 },
      }),
      lc.teacher.id,
    );
    expect(await draft(lc)).toMatchObject({ enabled: false, students: [] });
  });

  it('is for the course staff only', async () => {
    const { lc } = await troubled();
    const student = await bearer({ id: id(lc, 0) });
    for (const res of [
      await call('GET', `/courses/${lc.cid}/early-warning`, { headers: student }),
      await call('PUT', `/courses/${lc.cid}/early-warning/${id(lc, 0)}`, { headers: student, body: { decision: 'excluded' } }),
      await call('POST', `/courses/${lc.cid}/early-warning/handoff`, { headers: student }),
    ])
      expect(res.status).toBe(403);
    const other = await liveCourse(0);
    expect((await call('GET', `/courses/${lc.cid}/early-warning`, { headers: other.staffHeaders })).status).toBe(404);
    // A student of another course cannot be decided through this one.
    const outsider = await createUser();
    await addMember(other.cid, outsider, 'student', 1);
    expect((await decide(lc, outsider.id, { decision: 'confirmed' })).status).toBe(404);
  });
});

describe('deciding', () => {
  it('confirms, excludes and takes back; keeps the reasons as they stood; sends nothing', async () => {
    const { lc } = await troubled();
    const q = fakeQueue();
    const spy = testEnv({ UNICOU_PUSH_QUEUE: q.queue, FCM_SERVICE_ACCOUNT: '{"client_email":"x","private_key":"y"}' });

    const res = await call('PUT', `/courses/${lc.cid}/early-warning/${id(lc, 0)}`, {
      headers: lc.staffHeaders,
      env: spy,
      body: { decision: 'confirmed', note: '開學後少來' },
    });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ decision: 'confirmed', note: '開學後少來', new_rules: [] });
    expect((await decide(lc, id(lc, 1), { decision: 'excluded' })).status).toBe(200);
    expect((await draft(lc)).counts).toEqual({ pending: 0, confirmed: 1, excluded: 1 });
    expect(q.sent).toEqual([]);
    expect(await rows(`SELECT 1 FROM learning_alerts WHERE course_id = ?`, lc.cid)).toEqual([]);

    // Nothing points at student 2, so there is nothing to confirm.
    expect(await errCode(await decide(lc, id(lc, 2), { decision: 'confirmed' }))).toBe('earlyWarning.errNotListed');

    // The student comes back and hands the work in: the decision still says what the teacher saw.
    await run(`UPDATE assignments SET deleted_at = 1 WHERE course_id = ?`, lc.cid);
    const kept = (await draft(lc)).students.find((s) => s.user_id === id(lc, 0));
    expect(kept?.reasons.map((r) => r.rule)).toContain('overdue_homework');

    // A rule that starts to fire afterwards is pointed out, not silently added.
    await overdue(lc, '作業二');
    const excluded = (await draft(lc)).students.find((s) => s.user_id === id(lc, 1));
    expect(excluded).toMatchObject({ decision: 'excluded', new_rules: ['overdue_homework'] });

    const back = await decide(lc, id(lc, 1), { decision: null });
    expect(back.status).toBe(200);
    // The reply is the student as stored: the course is not worked out again for it, so it shows the reasons last decided on.
    const undone = await back.json<Student>();
    expect(undone).toMatchObject({ decision: null, note: null, new_rules: [] });
    expect(undone.reasons.map((r) => r.rule)).toEqual(['correct_rate']);
    // Student 1 is waiting again; the new assignment also brought student 2 in.
    expect((await draft(lc)).counts).toEqual({ pending: 2, confirmed: 1, excluded: 0 });
    expect((await decide(lc, id(lc, 0), { decision: 'maybe' })).status).toBe(400);
  });

  it('editing the note keeps what the teacher confirmed, and who and when', async () => {
    const { lc } = await troubled();
    expect((await decide(lc, id(lc, 0), { decision: 'confirmed', note: '開學後少來' })).status).toBe(200);
    const stored = () =>
      rows<{ reasons_json: string; decided_at: number; note: string | null }>(
        `SELECT reasons_json, decided_at, note FROM early_warning_reviews WHERE course_id = ? AND user_id = ?`,
        lc.cid,
        id(lc, 0),
      );
    const [before] = await stored();
    // The numbers move after the decision.
    await overdue(lc, '作業二');
    await new Promise((r) => setTimeout(r, 5));
    const res = await decide(lc, id(lc, 0), { decision: 'confirmed', note: '開學後少來，已約談' });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ note: '開學後少來，已約談' });
    const [after] = await stored();
    expect(after).toEqual({ ...before, note: '開學後少來，已約談' });
  });

  it('excluding clears the note', async () => {
    const { lc } = await troubled();
    expect((await decide(lc, id(lc, 0), { decision: 'confirmed', note: '開學後少來' })).status).toBe(200);
    const res = await decide(lc, id(lc, 0), { decision: 'excluded' });
    expect(await res.json()).toMatchObject({ decision: 'excluded', note: null });
    expect((await decide(lc, id(lc, 1), { decision: 'excluded', note: '另有安排' })).status).toBe(200);
    expect(await rows(`SELECT note FROM early_warning_reviews WHERE course_id = ? ORDER BY user_id`, lc.cid)).toEqual([
      { note: null },
      { note: null },
    ]);
  });

  it("a student's decision, note included, goes with their deleted account", async () => {
    const { lc } = await troubled();
    await decide(lc, id(lc, 0), { decision: 'confirmed', note: '開學後少來' });
    await decide(lc, id(lc, 1), { decision: 'excluded' });
    expect((await call('DELETE', '/me', { headers: await bearer({ id: id(lc, 0) }) })).status).toBe(204);
    expect(await rows(`SELECT user_id FROM early_warning_reviews WHERE course_id = ?`, lc.cid)).toEqual([{ user_id: id(lc, 1) }]);
  });

  it('decisions go with a deleted course', async () => {
    const { lc } = await troubled();
    await decide(lc, id(lc, 0), { decision: 'confirmed' });
    const kept = () => rows(`SELECT 1 FROM early_warning_reviews WHERE course_id = ?`, lc.cid);
    await cleanup(env);
    expect(await kept()).toHaveLength(1);
    await run(`UPDATE courses SET deleted_at = 1 WHERE id = ?`, lc.cid);
    await cleanup(env);
    expect(await kept()).toHaveLength(0);
  });
});

describe('POST /courses/:cid/early-warning/handoff', () => {
  it('exports only the confirmed, with only the needed columns, and audits the count', async () => {
    const { lc } = await troubled();
    expect(await errCode(await handoff(lc))).toBe('earlyWarning.errNothingConfirmed');
    await run(`UPDATE course_members SET student_no = 'B001' WHERE course_id = ? AND user_id = ?`, lc.cid, id(lc, 0));
    await run(`UPDATE users SET display_name = '甲同學' WHERE id = ?`, id(lc, 0));
    await run(`UPDATE users SET display_name = '乙同學' WHERE id = ?`, id(lc, 1));
    await decide(lc, id(lc, 0), { decision: 'confirmed', note: '=已約談' });
    await decide(lc, id(lc, 1), { decision: 'excluded' });

    const res = await handoff(lc);
    expect(res.status).toBe(200);
    expect(res.headers.get('Content-Type')).toContain('text/csv');
    const text = await res.text();
    const lines = text.trim().split('\r\n');
    expect(lines[0]?.replace('﻿', '')).toBe('課程,學期,學號,姓名,需要關心的原因,教師說明,確認日期,確認教師');
    expect(lines).toHaveLength(2);
    expect(text).toContain('B001,甲同學,');
    expect(text).toContain('連續缺席 2 次');
    expect(text).toContain('第二週');
    expect(text).toContain('作業一');
    expect(text).toContain("'=已約談"); // no formula injection
    expect(text).not.toContain('乙同學');
    expect(text).not.toContain(id(lc, 0));
    expect(text).not.toContain('@');
    expect(
      await rows(`SELECT details_json AS d FROM audit_events WHERE course_id = ? AND action = 'early_warning.export'`, lc.cid),
    ).toEqual([{ d: '{"students":1}' }]);

    // An English-locale teacher gets English labels; teacher-written content passes through as given.
    await run(`UPDATE users SET locale = 'en' WHERE id = ?`, lc.teacher.id);
    const enText = await (await handoff(lc)).text();
    expect(enText).toContain('Course,Semester,Student no.,Name,Reason for concern,Teacher note,Confirmation date,Confirmed by');
    expect(enText).toContain('2 consecutive absences');
    expect(enText).toContain("'=已約談");

    // A student who withdraws after being confirmed drops off the sheet.
    await run(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`, lc.cid, id(lc, 0));
    expect(await errCode(await handoff(lc))).toBe('earlyWarning.errNothingConfirmed');
  });
});
