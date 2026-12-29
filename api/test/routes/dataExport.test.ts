import { d1 } from '../pg';
/** POST /me/data-export (download my data, SDD §22.50.1): own data only, and nothing the app would not show. */
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../../src/lib/ids';
import { nowSeconds } from '../../src/lib/time';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';

const T = Date.now();
const run = (sql: string, ...args: unknown[]) =>
  d1
    .prepare(sql)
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
    `INSERT INTO calendar_feeds (user_id, token_hash, include_assignments, created_at, updated_at) VALUES (?, ?, 1, ?, ?)`,
    me.id,
    `SECRET-${me.id}`.padEnd(64, '0'), // 64 characters, unique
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
    // Every file of a submission is named, and none was removed.
    expect(hw.get('released-hw')).toMatchObject({ files_expired: false });
    expect(Array.isArray((hw.get('released-hw') as { file_names?: unknown }).file_names)).toBe(true);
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
    const row = await d1
      .prepare(`SELECT COUNT(*) AS n FROM audit_events WHERE actor_id = ? AND action = 'account.data_export'`)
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

describe('POST /me/data-export: study data, school identity and saved layouts', () => {
  it('lists review progress only for revealed, attributed questions of this person', async () => {
    const { me, other, teacher, cid } = await seed();
    const shown = await activity(cid, teacher, 'review-shown', { revealed: true });
    const hidden = await activity(cid, teacher, 'review-hidden');
    const anon = await activity(cid, teacher, 'review-anon', { anonymous: true, revealed: true });
    const running = await activity(cid, teacher, 'review-running', { status: 'open', revealed: true });
    for (const [a, u, step] of [
      [shown, me, 2],
      [hidden, me, 1],
      [anon, me, 1],
      [running, me, 1],
      [shown, other, 4],
    ] as const)
      await run(
        `INSERT INTO review_states (user_id, item_id, run_no, step, due_at, reviewed_at) VALUES (?, ?, 1, ?, ?, ?)`,
        u.id,
        a.item,
        step,
        T + 1000,
        T,
      );
    const res = await download(me);
    const text = await res.text();
    const body = JSON.parse(text) as { review_progress: Record<string, unknown>[] };
    expect(body.review_progress).toEqual([
      {
        course_id: cid,
        activity_id: shown.id,
        activity_title: 'review-shown',
        item_id: shown.item,
        step: 2,
        due_at: T + 1000,
        reviewed_at: T,
      },
    ]);
    for (const banned of [anon.id, anon.item, hidden.item, running.item, 'PROMPT ', 'KEY ']) expect(text).not.toContain(banned);
  });

  it('has study dates, the reminder hour, the school identity and own export layouts', async () => {
    const { me, other, teacher, cid } = await seed();
    for (const u of [me, other]) {
      await run(
        `INSERT INTO study_exams (id, user_id, title, exam_at, created_at) VALUES (?, ?, ?, ?, ?)`,
        uuidv7(),
        u.id,
        `EXAM ${u.id}`,
        T + 5000,
        T,
      );
      await run(`INSERT INTO study_reminders (user_id, hour, updated_at) VALUES (?, ?, ?)`, u.id, u === me ? 20 : 7, T);
      await run(
        `INSERT INTO user_school_identities (user_id, uniauth_school_id, student_no, affiliation, verified_at) VALUES (?, 'school-1', ?, 'student', ?)`,
        u.id,
        `NO-${u.id}`,
        T,
      );
    }
    for (const owner of [me.id, other.id, ''])
      await run(
        `INSERT INTO export_layouts (course_id, kind, user_id, config_json, updated_by, updated_at) VALUES (?, 'grade_summary', ?, ?, ?, ?)`,
        cid,
        owner,
        JSON.stringify({ owner: owner === me.id ? 'mine' : 'not-mine' }),
        teacher.id,
        T,
      );
    const text = await (await download(me)).text();
    expect(JSON.parse(text)).toMatchObject({
      study_exams: [{ title: `EXAM ${me.id}`, exam_at: T + 5000, created_at: T }],
      settings: {
        study_reminder: { hour: 20, last_sent_day: null },
        export_layouts: [{ course_id: cid, kind: 'grade_summary', layout: { owner: 'mine' }, updated_at: T }],
      },
      school_identity: { school_id: 'school-1', student_no: `NO-${me.id}`, affiliation: 'student', verified_at: T },
    });
    expect(text).not.toContain(other.id);
    expect(text).not.toContain('not-mine');
  });

  it('lists changes made through an AI tool: own things with content, a course only as the kind of change', async () => {
    const teacher = await createUser();
    const other = await createUser();
    const cid = await createCourse(teacher);
    const at = new Date().toISOString();
    for (const [actor, course, target, title] of [
      [teacher.id, null, 'timetable', 'Piano'],
      [teacher.id, cid, 'grade', 'SECRET-STUDENT'],
      [other.id, null, 'timetable', 'SECRET-OTHER'],
    ])
      await run(
        `INSERT INTO ai_changes (id, actor_id, course_id, target, action, title, before_json, after_json, created_at)
         VALUES (?, ?, ?, ?, 'edit', ?, ?::jsonb, ?::jsonb, ?)`,
        uuidv7(),
        actor,
        course,
        target,
        title,
        JSON.stringify({ title }),
        JSON.stringify({ title }),
        at,
      );
    const res = await download(teacher);
    const text = await res.text();
    expect(text).not.toContain('SECRET');
    const list = (JSON.parse(text) as { ai_tool_changes: unknown[] }).ai_tool_changes;
    expect(list).toHaveLength(2);
    expect(list).toContainEqual(expect.objectContaining({ course_id: null, title: 'Piano', after: { title: 'Piano' } }));
    expect(list).toContainEqual(expect.objectContaining({ course_id: cid, target: 'grade', title: null, before: null }));
  });

  it("keeps the confidence level in the person's own answer", async () => {
    const { me, teacher, cid } = await seed();
    const a = await activity(cid, teacher, 'sure');
    await answered(a, me, 'with-confidence');
    await run(`UPDATE responses SET answer_json = ? WHERE activity_id = ?`, JSON.stringify({ text: 'x', confidence: 'sure' }), a.id);
    const body = await (await download(me)).json<{ answers: { activity_title: string; answer: unknown }[] }>();
    expect(body.answers.find((x) => x.activity_title === 'sure')?.answer).toEqual({ text: 'x', confidence: 'sure' });
  });

  it('lists the teacher application without anything the applicant typed in (SDD §22.33)', async () => {
    const me = await createUser();
    const h = await bearer(me);
    const res = await call('POST', '/me/teacher-application', {
      headers: h,
      body: { school_id: null, unit_title: 'OLD-TITLE', note: 'OLD-NOTE' },
    });
    expect(res.status).toBe(201);
    const text = await (await download(me)).text();
    const apps = (JSON.parse(text) as { teacher_applications: Record<string, unknown>[] }).teacher_applications;
    expect(apps).toEqual([expect.objectContaining({ status: 'pending', school_email: false, auto_rule: null })]);
    expect(apps[0]).not.toHaveProperty('unit_title');
    expect(apps[0]).not.toHaveProperty('note');
    expect(text).not.toContain('OLD-TITLE');
    expect(text).not.toContain('OLD-NOTE');
  });

  it('says when they made themselves a teacher, while that is on record (SDD §22.108)', async () => {
    const me = await createUser({ role: 'teacher' });
    const own = async () => (await (await download(me)).json<{ self_teacher: unknown }>()).self_teacher;
    expect(await own()).toBeNull();
    await d1.prepare('INSERT INTO self_teachers (user_id, since) VALUES (?, 1000)').bind(me.id).run();
    expect(await own()).toEqual({ since: 1000, notified_at: null });
  });
});
