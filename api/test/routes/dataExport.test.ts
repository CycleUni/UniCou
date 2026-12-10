/** POST /me/data-export (下載我的資料, SDD §22.50.1): own data only, and nothing the app would not show. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../../src/lib/ids';
import { nowSeconds } from '../../src/lib/time';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';

const T = Date.now();
const run = (sql: string, ...args: unknown[]) =>
  env.UNICOU_DB.prepare(sql)
    .bind(...args)
    .run();

async function activity(
  cid: string,
  by: TestUser,
  title: string,
  o: { kind?: string; status?: string; anonymous?: boolean; revealed?: boolean; group?: boolean } = {},
) {
  const id = uuidv7();
  const item = uuidv7();
  await run(
    `INSERT INTO activities (id, course_id, kind, title, status, answer_mode, anonymous, revealed, status_changed_at, flushed_at, hard_close_at, created_by, created_at, updated_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    id,
    cid,
    o.kind ?? 'question',
    title,
    o.status ?? 'closed',
    o.group ? 'group' : 'individual',
    o.anonymous ? 1 : 0,
    o.revealed ? 1 : 0,
    T,
    T,
    T,
    by.id,
    T,
    T,
  );
  await run(
    `INSERT INTO activity_items (id, activity_id, type, prompt, correct_text) VALUES (?, ?, 'text', ?, ?)`,
    item,
    id,
    `PROMPT ${title}`,
    `KEY ${title}`,
  );
  return { id, item };
}

async function answered(a: { id: string; item: string }, user: TestUser, text: string, groupId: string | null = null) {
  const sub = uuidv7();
  const rk = groupId === null ? `u:${user.id}` : `g:${groupId}`;
  await run(
    `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, group_id, status, submitted_at, total_score)
     VALUES (?, ?, 1, ?, ?, ?, 'graded', ?, 7)`,
    sub,
    a.id,
    rk,
    user.id,
    groupId,
    T,
  );
  await run(
    `INSERT INTO responses (id, submission_id, activity_id, item_id, run_no, respondent_key, user_id, group_id, answer_json, is_correct, score, submitted_at)
     VALUES (?, ?, ?, ?, 1, ?, ?, ?, ?, 1, 7, ?)`,
    uuidv7(),
    sub,
    a.id,
    a.item,
    rk,
    user.id,
    groupId,
    JSON.stringify({ text }),
    T,
  );
}

async function homework(cid: string, by: TestUser, student: TestUser, title: string, released: boolean) {
  const hid = uuidv7();
  const file = uuidv7();
  await run(
    `INSERT INTO assignments (id, course_id, title, status, created_by, max_score, scores_released, created_at, updated_at)
     VALUES (?, ?, ?, 'published', ?, 100, ?, ?, ?)`,
    hid,
    cid,
    title,
    by.id,
    released ? 1 : 0,
    T,
    T,
  );
  await run(
    `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, original_name, status, created_at, committed_at)
     VALUES (?, ?, ?, 'assignment_submission', ?, 'application/pdf', 1, ?, 'committed', ?, ?)`,
    file,
    student.id,
    cid,
    `k/${file}`,
    `${title}.pdf`,
    T,
    T,
  );
  await run(
    `INSERT INTO assignment_submissions (assignment_id, user_id, file_id, submitted_at, score, feedback, graded_by, graded_at)
     VALUES (?, ?, ?, ?, 91, ?, ?, ?)`,
    hid,
    student.id,
    file,
    T,
    `FEEDBACK ${title}`,
    by.id,
    T,
  );
}

async function seed() {
  const teacher = await createUser({ role: 'teacher' });
  const me = await createUser();
  const other = await createUser();
  const cid = await createCourse(teacher, { title: '資料結構' });
  await addMember(cid, me, 'student', 1);
  await addMember(cid, other, 'student', 2);

  await answered(await activity(cid, teacher, 'revealed', { kind: 'exam', revealed: true }), me, 'mine-revealed');
  await answered(await activity(cid, teacher, 'hidden', { kind: 'exam' }), me, 'mine-hidden');
  await answered(await activity(cid, teacher, 'running', { kind: 'exam', status: 'open', revealed: true }), me, 'mine-running');
  await answered(await activity(cid, teacher, 'anon', { anonymous: true, revealed: true }), me, 'mine-anonymous');
  await answered(await activity(cid, teacher, 'theirs'), other, 'someone-else');

  const grp = await activity(cid, teacher, 'group', { group: true });
  const gid = uuidv7();
  for (const u of [me, other])
    await run(
      `INSERT INTO activity_group_snapshots (activity_id, run_no, group_id, group_name, user_id) VALUES (?, 1, ?, 'G1', ?)`,
      grp.id,
      gid,
      u.id,
    );
  await answered(grp, other, 'our-group-answer', gid);

  await homework(cid, teacher, me, 'released-hw', true);
  await homework(cid, teacher, me, 'held-hw', false);

  await run(
    `INSERT INTO calendar_feeds (user_id, token, include_assignments, created_at, updated_at) VALUES (?, ?, 1, ?, ?)`,
    me.id,
    `SECRET-${me.id}`, // 43 characters, unique
    T,
    T,
  );
  await run(
    `INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, 'ios', ?, ?)`,
    `SECRET-PUSH-${me.id}`,
    me.id,
    T,
    T,
  );

  const sheet = uuidv7();
  await run(
    `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, status_changed_at, flushed_at, created_by, created_at)
     VALUES (?, ?, '第一週', 'quick', 'closed', 10, 10, ?, ?, ?, ?)`,
    sheet,
    cid,
    T,
    T,
    teacher.id,
    T,
  );
  await run(
    `INSERT INTO attendance_records (attendance_id, user_id, status, lat, lng, device_id, updated_at) VALUES (?, ?, 'on_time', 25.0339, 121.5645, 'SECRET-DEVICE', ?)`,
    sheet,
    me.id,
    T,
  );
  return { teacher, me, other, cid };
}

interface Export {
  format: string;
  profile: { user_id: string };
  courses: { course_id: string; title: string; attendance_included: boolean }[];
  grades: Record<string, unknown>[];
  attendance: Record<string, unknown>[];
  answers: { activity_title: string; answer: { text: string }; is_correct?: boolean; score?: number; sent_by_me?: boolean }[];
  submissions: { activity_title: string; total_score?: number }[];
  assignment_submissions: { assignment_title: string; score?: number; feedback?: string }[];
}

const download = async (u: TestUser) => call('POST', '/me/data-export', { headers: await bearer(u) });

describe('POST /me/data-export', () => {
  it('gives own data as a JSON attachment, scores only once revealed or released', async () => {
    const { me, cid } = await seed();
    const res = await download(me);
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    expect(res.headers.get('Content-Disposition')).toMatch(/^attachment; filename="unicou-my-data-\d{4}-\d{2}-\d{2}\.json"$/);
    const body = await res.json<Export>();
    expect(body.format).toBe('unicou.my-data');
    expect(body.profile.user_id).toBe(me.id);
    expect(body.courses).toEqual([expect.objectContaining({ course_id: cid, title: '資料結構', attendance_included: true })]);
    expect(body.attendance).toEqual([expect.objectContaining({ status: 'on_time', title: '第一週' })]);

    const by = new Map(body.answers.map((a) => [a.activity_title, a]));
    expect([...by.keys()].sort()).toEqual(['group', 'hidden', 'revealed']);
    expect(by.get('revealed')).toMatchObject({ answer: { text: 'mine-revealed' }, is_correct: true, score: 7 });
    expect(by.get('hidden')).not.toHaveProperty('is_correct');
    expect(by.get('hidden')).not.toHaveProperty('score');
    expect(by.get('group')).toMatchObject({ answer: { text: 'our-group-answer' }, sent_by_me: false });

    expect(body.submissions.map((s) => s.activity_title).sort()).toEqual(['hidden', 'revealed']);
    expect(body.submissions.find((s) => s.activity_title === 'revealed')?.total_score).toBe(7);
    expect(body.submissions.find((s) => s.activity_title === 'hidden')).not.toHaveProperty('total_score');

    const hw = new Map(body.assignment_submissions.map((h) => [h.assignment_title, h]));
    expect(hw.get('released-hw')).toMatchObject({ score: 91, feedback: 'FEEDBACK released-hw' });
    expect(hw.get('held-hw')).not.toHaveProperty('score');
    expect(hw.get('held-hw')).not.toHaveProperty('feedback');
  });

  it('never carries anonymous or running answers, questions, answer keys, others, secrets or coordinates', async () => {
    const { me, other, teacher } = await seed();
    const text = await (await download(me)).text();
    for (const banned of [
      'mine-anonymous',
      'mine-running',
      'someone-else',
      'PROMPT ',
      'KEY ',
      'FEEDBACK held-hw',
      'SECRET-',
      'password',
      '121.5645',
      other.id,
      other.email,
      teacher.id,
    ])
      expect(text).not.toContain(banned);
  });

  it('includes the weighted grade only where the course shows it', async () => {
    const { me, cid } = await seed();
    expect((await (await download(me)).json<Export>()).grades).toEqual([]);
    await run(`INSERT INTO grade_schemes (course_id, config_json, visible_to_students, updated_at) VALUES (?, '{}', 1, ?)`, cid, T);
    expect((await (await download(me)).json<Export>()).grades).toEqual([expect.objectContaining({ course_id: cid, auditing: false })]);
  });

  it('leaves out attendance of a course whose history view is off', async () => {
    const { me, cid } = await seed();
    await run(`UPDATE courses SET student_history_enabled = 0 WHERE id = ?`, cid);
    const body = await (await download(me)).json<Export>();
    expect(body.attendance).toEqual([]);
    expect(body.courses[0]?.attendance_included).toBe(false);
  });

  it('needs a recent sign-in, and writes an audit row', async () => {
    const me = await createUser();
    const stale = await call('POST', '/me/data-export', { headers: await bearer(me, { authTime: nowSeconds() - 3600 }) });
    expect(stale.status).toBe(401);
    expect(await errCode(stale)).toBe('auth.errRecentSignInRequired');
    expect((await download(me)).status).toBe(200);
    const row = await env.UNICOU_DB.prepare(`SELECT COUNT(*) AS n FROM audit_events WHERE actor_id = ? AND action = 'account.data_export'`)
      .bind(me.id)
      .first<{ n: number }>();
    expect(row?.n).toBe(1);
  });

  it('is limited per person', async () => {
    const me = await createUser();
    const limited = testEnv({ RATE_LIMIT_IN_TEST: '1' });
    const headers = await bearer(me);
    const statuses = [];
    for (let i = 0; i < 6; i++) statuses.push((await call('POST', '/me/data-export', { headers, env: limited })).status);
    expect(statuses).toEqual([200, 200, 200, 200, 200, 429]);
  });
});
