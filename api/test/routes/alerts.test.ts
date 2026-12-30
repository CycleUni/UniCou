import { d1 } from '../pg';
/** Learning alerts (T-ALT-01–05, SDD §22.20): rules, daily evaluation, staff handling, school statistics. */
import { env } from 'cloudflare:workers';
import { unzipSync, strFromU8 } from 'fflate';
import { describe, expect, it } from 'vitest';
import { setQueryProbe, withDb } from '../../src/db';
import type { Env } from '../../src/env';
import { CRON_JOBS } from '../../src/jobs';
import { learningAlerts } from '../../src/jobs/learningAlerts';
import { DEFAULT_ALERT_CONFIG } from '../../src/schemas/alerts';
import { attendanceCandidates, evaluateCourse } from '../../src/services/alerts/alerts';
import { call, errCode, fakeQueue, pushItems, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createSchool, createUser } from '../helpers/fixtures';
import { liveCourse, type LiveCourse } from '../helpers/live';

const db = d1;
const DAY = 86_400_000;
const run = (q: string, ...args: unknown[]) =>
  db
    .prepare(q)
    .bind(...args)
    .run();

/** Members joined long ago, so every unit below counts for them. */
async function backdate(lc: LiveCourse, at = Date.now() - 100 * DAY) {
  await run(`UPDATE course_members SET created_at = ? WHERE course_id = ?`, at, lc.cid);
}

let sheetClock = Date.now() - 50 * DAY;
async function sheet(lc: LiveCourse, statuses: (string | null)[]) {
  const id = crypto.randomUUID();
  sheetClock += DAY;
  await run(
    `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, opened_at, status_changed_at, flushed_at, created_by, created_at)
     VALUES (?, ?, 'S', 'quick', 'closed', 5, 10, ?, ?, ?, ?, ?)`,
    id,
    lc.cid,
    sheetClock,
    sheetClock,
    sheetClock,
    lc.teacher.id,
    sheetClock,
  );
  for (const [i, st] of statuses.entries())
    if (st !== null)
      await run(
        `INSERT INTO attendance_records (attendance_id, user_id, status, updated_at) VALUES (?, ?, ?, ?)`,
        id,
        lc.students[i]?.id,
        st,
        sheetClock,
      );
}

/** A closed one-item question; `answered[i]` = student i answered. */
async function question(lc: LiveCourse, answered: boolean[]) {
  const id = crypto.randomUUID();
  const item = crypto.randomUUID();
  sheetClock += DAY;
  await run(
    `INSERT INTO activities (id, course_id, kind, title, status, closed_at, status_changed_at, flushed_at, created_by, created_at, updated_at)
     VALUES (?, ?, 'question', 'Q', 'closed', ?, ?, ?, ?, ?, ?)`,
    id,
    lc.cid,
    sheetClock,
    sheetClock,
    sheetClock,
    lc.teacher.id,
    sheetClock,
    sheetClock,
  );
  await run(`INSERT INTO activity_items (id, activity_id, type) VALUES (?, ?, 'text')`, item, id);
  for (const [i, yes] of answered.entries()) {
    if (!yes) continue;
    const u = lc.students[i]?.id ?? '';
    const sub = crypto.randomUUID();
    await run(
      `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status, submitted_at) VALUES (?, ?, 1, ?, ?, 'submitted', ?)`,
      sub,
      id,
      `u:${u}`,
      u,
      sheetClock,
    );
    await run(
      `INSERT INTO responses (id, submission_id, activity_id, item_id, run_no, respondent_key, user_id, answer_json, submitted_at)
       VALUES (?, ?, ?, ?, 1, ?, ?, '{}', ?)`,
      crypto.randomUUID(),
      sub,
      id,
      item,
      `u:${u}`,
      u,
      sheetClock,
    );
  }
}

async function overdueAssignment(lc: LiveCourse) {
  await run(
    `INSERT INTO assignments (id, course_id, title, status, due_at, created_by, created_at, updated_at) VALUES (?, ?, 'HW', 'published', ?, ?, ?, ?)`,
    crypto.randomUUID(),
    lc.cid,
    Date.now() - DAY,
    lc.teacher.id,
    Date.now() - 10 * DAY,
    Date.now() - 10 * DAY,
  );
}

/** Rules other than the ones under test switched off, so each test sees only its own alerts. */
async function only(lc: LiveCourse, on: Partial<typeof DEFAULT_ALERT_CONFIG>) {
  const off = Object.fromEntries(
    Object.entries(DEFAULT_ALERT_CONFIG)
      .filter(([k]) => k !== 'enabled')
      .map(([k, v]) => [k, { ...(v as object), enabled: false }]),
  );
  const res = await call('PUT', `/courses/${lc.cid}/alert-settings`, {
    body: { ...off, enabled: true, ...on, rev: 0 },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(200);
}

async function alertRows(cid: string) {
  return (
    await db
      .prepare(`SELECT user_id, rule, value, status, cleared_at, episode FROM learning_alerts WHERE course_id = ? ORDER BY user_id, rule`)
      .bind(cid)
      .all<{
        user_id: string;
        rule: string;
        value: number;
        status: string;
        cleared_at: number | null;
        episode: number;
      }>()
  ).results;
}

const FCM = '{"client_email":"x","private_key":"y"}';
function pushEnv(): { sent: unknown[]; env: Env } {
  const q = fakeQueue();
  return { sent: q.sent, env: testEnv({ UNICOU_PUSH_QUEUE: q.queue, FCM_SERVICE_ACCOUNT: FCM }) };
}
async function device(userId: string) {
  await run(
    `INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, 'ios', ?, ?)`,
    crypto.randomUUID(),
    userId,
    1,
    1,
  );
}

describe('alert rules (pure)', () => {
  const at = (i: number) => 1_000 + i;
  it('counts the absence streak from the latest sheet and the absence rate', () => {
    const rows = [
      { user_id: 'a', status: 'absent' as const, at: at(3) },
      { user_id: 'a', status: 'absent' as const, at: at(2) },
      { user_id: 'a', status: 'on_time' as const, at: at(1) },
      { user_id: 'b', status: 'absent' as const, at: at(3) },
      { user_id: 'b', status: 'late' as const, at: at(2) },
      { user_id: 'b', status: 'leave' as const, at: at(1) },
    ];
    const c = attendanceCandidates(rows, DEFAULT_ALERT_CONFIG);
    expect(c).toContainEqual({ user_id: 'a', rule: 'consecutive_absence', value: 2, threshold: 2 });
    expect(c).toContainEqual({ user_id: 'a', rule: 'absence_rate', value: 66.7, threshold: 20 });
    expect(c.find((x) => x.user_id === 'b' && x.rule === 'consecutive_absence')).toBeUndefined();
    expect(c).toContainEqual({ user_id: 'b', rule: 'absence_rate', value: 33.3, threshold: 20 });
    const strict = { ...DEFAULT_ALERT_CONFIG, absence_rate: { enabled: true, percent: 20, min_sheets: 4 } };
    expect(attendanceCandidates(rows, strict).some((x) => x.rule === 'absence_rate')).toBe(false);
  });
});

describe('GET|PUT /courses/:cid/alert-settings', () => {
  it('defaults to every rule on; staff save with rev and the department; students are refused', async () => {
    const lc = await liveCourse(1);
    const got = await call('GET', `/courses/${lc.cid}/alert-settings`, { headers: lc.staffHeaders });
    expect(await got.json()).toMatchObject({ ...DEFAULT_ALERT_CONFIG, rev: 0, department: null });

    const body = { ...DEFAULT_ALERT_CONFIG, consecutive_absence: { enabled: true, count: 3 }, department: '資訊工程學系', rev: 0 };
    const put = await call('PUT', `/courses/${lc.cid}/alert-settings`, { body, headers: lc.staffHeaders });
    expect(put.status).toBe(200);
    expect(await put.json()).toMatchObject({ consecutive_absence: { count: 3 }, department: '資訊工程學系', rev: 1 });

    const stale = await call('PUT', `/courses/${lc.cid}/alert-settings`, { body, headers: lc.staffHeaders });
    expect(stale.status).toBe(409);
    const bad = await call('PUT', `/courses/${lc.cid}/alert-settings`, {
      body: { ...body, rev: 1, consecutive_absence: { enabled: true, count: 1 } },
      headers: lc.staffHeaders,
    });
    expect(bad.status).toBe(400);

    const student = await bearer(lc.students[0] ?? { id: '' });
    expect((await call('GET', `/courses/${lc.cid}/alert-settings`, { headers: student })).status).toBe(403);
    expect((await call('GET', `/courses/${lc.cid}/alerts`, { headers: student })).status).toBe(403);
  });
});

describe('daily evaluation', () => {
  it('alerts consecutive absences once, clears when the student is back, re-opens a new episode', async () => {
    const lc = await liveCourse(2);
    await backdate(lc);
    await only(lc, { consecutive_absence: { enabled: true, count: 2 } });
    await sheet(lc, ['on_time', 'on_time']);
    await sheet(lc, ['absent', 'on_time']);
    await sheet(lc, ['absent', 'absent']);

    expect(await evaluateCourse(env, lc.cid)).toMatchObject({ created: 1, cleared: 0 });
    expect(await alertRows(lc.cid)).toEqual([
      { user_id: lc.students[0]?.id, rule: 'consecutive_absence', value: 2, status: 'open', cleared_at: null, episode: 1 },
    ]);
    // Same condition next day: no new alert.
    expect(await evaluateCourse(env, lc.cid)).toMatchObject({ created: 0, cleared: 0 });

    await sheet(lc, ['on_time', 'on_time']);
    expect(await evaluateCourse(env, lc.cid)).toMatchObject({ created: 0, cleared: 1 });
    await sheet(lc, ['absent', 'on_time']);
    await sheet(lc, ['absent', 'on_time']);
    expect(await evaluateCourse(env, lc.cid)).toMatchObject({ created: 1 });
    expect(await alertRows(lc.cid)).toMatchObject([{ status: 'open', cleared_at: null, episode: 2 }]);
  });

  it('writes one statement per kind of change, however many alerts there are', async () => {
    const course = async (students: number) => {
      const lc = await liveCourse(students);
      await backdate(lc);
      await only(lc, { consecutive_absence: { enabled: true, count: 2 }, absence_rate: { enabled: true, percent: 20, min_sheets: 3 } });
      const all = (s: string) => lc.students.map(() => s);
      await sheet(lc, all('on_time'));
      await sheet(lc, all('absent'));
      await sheet(lc, all('absent'));
      const statements = async () => {
        const sent: string[] = [];
        const report = await withDb(undefined, async () => {
          setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
          try {
            return await evaluateCourse(env, lc.cid);
          } finally {
            setQueryProbe(undefined);
          }
        });
        return { n: sent.length, writes: sent.filter((q) => /^\s*(insert into|update) "?learning_alerts/i.test(q)).length, report };
      };
      const first = await statements();
      expect(first.report).toMatchObject({ fired: students * 2, created: students });
      expect(first.writes).toBe(1);
      const second = await statements();
      expect(second.report).toMatchObject({ fired: students * 2, created: 0, cleared: 0 });
      expect(second.writes).toBe(1);
      // A whole and a fractional value in one write, both kept.
      expect(new Set((await alertRows(lc.cid)).map((r) => `${r.rule}:${r.value}`))).toEqual(
        new Set(['consecutive_absence:2', 'absence_rate:66.7']),
      );
      return [first.n, second.n];
    };
    expect(await course(12)).toEqual(await course(2));
  });

  it('with every rule on, a course with nothing new costs four statements: one read, the answers, the grades, the write', async () => {
    const lc = await liveCourse(2);
    await backdate(lc);
    for (let i = 0; i < 5; i++) await question(lc, [true, false]);
    await sheet(lc, ['on_time', 'absent']);
    await sheet(lc, ['on_time', 'absent']);
    await overdueAssignment(lc);
    const first = await evaluateCourse(env, lc.cid);
    expect(first.created).toBeGreaterThan(0);
    const sent: string[] = [];
    const second = await withDb(undefined, async () => {
      setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
      try {
        return await evaluateCourse(env, lc.cid);
      } finally {
        setQueryProbe(undefined);
      }
    });
    expect(second).toMatchObject({ fired: first.fired, created: 0, cleared: 0 });
    expect(new Set((await alertRows(lc.cid)).map((r) => r.rule))).toEqual(
      new Set(['consecutive_absence', 'answer_rate', 'grade', 'overdue_homework']),
    );
    expect(sent).toHaveLength(4);
  });

  it('settings and the course are read at evaluation: a rule switched off clears its alerts, an archived course is left alone', async () => {
    const lc = await liveCourse(1);
    await backdate(lc);
    for (let i = 0; i < 5; i++) await question(lc, [false]);
    await sheet(lc, ['absent']);
    await sheet(lc, ['absent']);
    await overdueAssignment(lc);
    await evaluateCourse(env, lc.cid);
    await only(lc, { consecutive_absence: { enabled: true, count: 2 } });
    expect(await evaluateCourse(env, lc.cid)).toMatchObject({ fired: 1, created: 0 });
    const active = async () => (await alertRows(lc.cid)).filter((r) => r.cleared_at === null).map((r) => r.rule);
    expect(await active()).toEqual(['consecutive_absence']);
    await run(`UPDATE courses SET archived_at = 1 WHERE id = ?`, lc.cid);
    await sheet(lc, ['on_time']);
    expect(await evaluateCourse(env, lc.cid)).toEqual({ fired: 0, created: 0, cleared: 0, notified: 0 });
    expect(await active()).toEqual(['consecutive_absence']);
  });

  it('refreshes, clears, re-opens and adds in one run, leaving what staff wrote on the others', async () => {
    const lc = await liveCourse(4);
    await backdate(lc);
    await only(lc, { consecutive_absence: { enabled: true, count: 2 } });
    const [still, clears, reopens, adds] = lc.students.map((s) => s.id);
    await sheet(lc, ['absent', 'absent', 'absent', 'on_time']);
    await sheet(lc, ['absent', 'absent', 'absent', 'on_time']);
    await evaluateCourse(env, lc.cid);
    await run(`UPDATE learning_alerts SET cleared_at = 1 WHERE course_id = ? AND user_id = ?`, lc.cid, reopens);
    await run(
      `UPDATE learning_alerts SET status = 'cared', note = 'n', handled_by = ?, handled_at = 5 WHERE course_id = ?`,
      lc.teacher.id,
      lc.cid,
    );
    await sheet(lc, ['absent', 'on_time', 'absent', 'absent']);
    await sheet(lc, ['absent', 'on_time', 'absent', 'absent']);
    expect(await evaluateCourse(env, lc.cid)).toMatchObject({ fired: 3, created: 2, cleared: 1 });
    const rows = (
      await db
        .prepare(
          `SELECT user_id, value, status, note, handled_by, handled_at, cleared_at, episode, rev FROM learning_alerts WHERE course_id = ?`,
        )
        .bind(lc.cid)
        .all<{ user_id: string }>()
    ).results;
    const of = (id: string | undefined) => rows.find((r) => r.user_id === id);
    const handled = { status: 'cared', note: 'n', handled_by: lc.teacher.id, handled_at: 5 };
    expect(of(still)).toMatchObject({ ...handled, value: 4, cleared_at: null, episode: 1, rev: 0 });
    expect(of(clears)).toMatchObject({ ...handled, value: 2, cleared_at: expect.any(Number) as number, episode: 1, rev: 1 });
    expect(of(reopens)).toMatchObject({
      status: 'open',
      note: 'n',
      handled_by: null,
      handled_at: null,
      value: 4,
      cleared_at: null,
      episode: 2,
      rev: 1,
    });
    expect(of(adds)).toMatchObject({ status: 'open', note: null, value: 2, cleared_at: null, episode: 1, rev: 0 });
  });

  it('answer rate over the last N questions, skipping students who joined after them', async () => {
    const lc = await liveCourse(3);
    await backdate(lc);
    await only(lc, { answer_rate: { enabled: true, recent: 3, percent: 50 } });
    await question(lc, [true, true, false]);
    await question(lc, [true, false, false]);
    await question(lc, [true, false, false]);
    await run(`UPDATE course_members SET created_at = ? WHERE user_id = ?`, Date.now(), lc.students[2]?.id);
    await evaluateCourse(env, lc.cid);
    expect(await alertRows(lc.cid)).toEqual([
      { user_id: lc.students[1]?.id, rule: 'answer_rate', value: 33.3, status: 'open', cleared_at: null, episode: 1 },
    ]);
  });

  it('overdue homework and the weighted grade', async () => {
    const lc = await liveCourse(2);
    await backdate(lc);
    await only(lc, { overdue_homework: { enabled: true, count: 1 }, grade: { enabled: true, below: 60 } });
    await overdueAssignment(lc);
    await sheet(lc, ['on_time', 'absent']);
    await evaluateCourse(env, lc.cid);
    const rows = await alertRows(lc.cid);
    expect(rows.filter((r) => r.rule === 'overdue_homework')).toHaveLength(2);
    expect(rows.filter((r) => r.rule === 'grade').map((r) => r.user_id)).toEqual([lc.students[1]?.id]);
  });

  it('a switched-off course is not evaluated', async () => {
    const lc = await liveCourse(1);
    await backdate(lc);
    await call('PUT', `/courses/${lc.cid}/alert-settings`, {
      body: { ...DEFAULT_ALERT_CONFIG, enabled: false, rev: 0 },
      headers: lc.staffHeaders,
    });
    await sheet(lc, ['absent']);
    await sheet(lc, ['absent']);
    expect(await evaluateCourse(env, lc.cid)).toMatchObject({ created: 0, fired: 0 });
  });

  it('the cron job runs daily and pushes one count to staff with a device', async () => {
    expect(CRON_JOBS['0 23 * * *']?.map((j) => j.name)).toEqual(['learning-alerts', 'question-set-expiry', 'self-teacher-expiry']);
    const lc = await liveCourse(2);
    await backdate(lc);
    await only(lc, { consecutive_absence: { enabled: true, count: 2 } });
    await sheet(lc, ['absent', 'absent']);
    await sheet(lc, ['absent', 'absent']);
    await device(lc.teacher.id);
    const p = pushEnv();
    const report = await learningAlerts(p.env);
    expect(report.failed).toBe(0);
    const mine = pushItems(p.sent).filter((m) => (m as { course_id: string }).course_id === lc.cid);
    expect(mine).toEqual([expect.objectContaining({ kind: 'deliver', event: 'alert', user_id: lc.teacher.id, count: 2, ref_id: lc.cid })]);
    // Students never receive the alert push.
    expect(mine.some((m) => lc.students.some((s) => s.id === (m as { user_id: string }).user_id))).toBe(false);
  });
});

describe('staff handling', () => {
  async function alerted() {
    const lc = await liveCourse(1);
    await backdate(lc);
    await only(lc, { consecutive_absence: { enabled: true, count: 2 } });
    await sheet(lc, ['absent']);
    await sheet(lc, ['absent']);
    await evaluateCourse(env, lc.cid);
    const list = await call('GET', `/courses/${lc.cid}/alerts`, { headers: lc.staffHeaders });
    const body = await list.json<{ results: { id: string; rev: number; status: string }[]; counts: Record<string, number> }>();
    const first = body.results[0];
    if (!first) throw new Error('no alert');
    return { lc, alert: first, counts: body.counts };
  }

  it('lists, marks cared / resolved with a note, optimistic lock', async () => {
    const { lc, alert, counts } = await alerted();
    expect(counts).toEqual({ open: 1, cared: 0, resolved: 0 });
    const res = await call('PATCH', `/courses/${lc.cid}/alerts/${alert.id}`, {
      body: { rev: alert.rev, status: 'resolved', note: '已與學生面談' },
      headers: lc.staffHeaders,
    });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({
      status: 'resolved',
      note: '已與學生面談',
      rev: alert.rev + 1,
      handled_by_name: expect.any(String) as unknown,
    });
    const stale = await call('PATCH', `/courses/${lc.cid}/alerts/${alert.id}`, {
      body: { rev: alert.rev, status: 'open' },
      headers: lc.staffHeaders,
    });
    expect(stale.status).toBe(409);
    const filtered = await call('GET', `/courses/${lc.cid}/alerts?status=open`, { headers: lc.staffHeaders });
    expect((await filtered.json<{ results: unknown[] }>()).results).toHaveLength(0);
    // Another course's id is 404.
    const other = await liveCourse(1);
    expect(
      (await call('PATCH', `/courses/${other.cid}/alerts/${alert.id}`, { body: { rev: 1 }, headers: other.staffHeaders })).status,
    ).toBe(404);
  });

  it('sends one care message per episode to the student, without the word "alert"', async () => {
    const { lc, alert } = await alerted();
    const student = lc.students[0]?.id ?? '';
    const p = pushEnv();
    const path = `/courses/${lc.cid}/alerts/${alert.id}/care`;
    const noDevice = await call('POST', path, { body: { message: '最近還好嗎？' }, headers: lc.staffHeaders, env: p.env });
    expect(await errCode(noDevice)).toBe('alerts.errNoDevice');

    await device(student);
    const ok = await call('POST', path, { body: { message: '最近還好嗎？' }, headers: lc.staffHeaders, env: p.env });
    expect(ok.status).toBe(200);
    expect(await ok.json()).toMatchObject({ status: 'cared', care_sent_at: expect.any(Number) as unknown });
    expect(pushItems(p.sent)).toEqual([
      expect.objectContaining({ kind: 'deliver', event: 'care', user_id: student, ref_title: '最近還好嗎？' }),
    ]);
    expect(JSON.stringify(p.sent)).not.toContain('預警');

    const again = await call('POST', path, { body: { message: '再問一次' }, headers: lc.staffHeaders, env: p.env });
    expect(await errCode(again)).toBe('alerts.errCareAlreadySent');
    expect((await call('POST', path, { body: { message: '' }, headers: lc.staffHeaders, env: p.env })).status).toBe(400);
  });
});

describe('GET /admin/stats/alerts', () => {
  it('aggregates by department and course within the school; exports CSV and xlsx', async () => {
    const school = await createSchool();
    const other = await createSchool();
    const teacher = await createUser({ role: 'teacher', schoolId: school });
    const cid = await createCourse(teacher, { title: '微積分' });
    await run(`UPDATE courses SET department = '數學系' WHERE id = ?`, cid);
    const s1 = await createUser({ schoolId: school });
    await addMember(cid, s1, 'student', 1);
    const lc: LiveCourse = { cid, teacher, students: [s1], staffHeaders: await bearer(teacher), stub: undefined as never };
    await backdate(lc);
    await only(lc, { consecutive_absence: { enabled: true, count: 2 }, absence_rate: { enabled: true, percent: 20, min_sheets: 2 } });
    await sheet(lc, ['absent']);
    await sheet(lc, ['absent']);
    await evaluateCourse(env, cid);

    const foreignTeacher = await createUser({ role: 'teacher', schoolId: other });
    const foreign = await liveCourse(0);
    await run(`UPDATE courses SET owner_id = ? WHERE id = ?`, foreignTeacher.id, foreign.cid);

    const admin = await createUser({ role: 'admin', adminScope: 'school', schoolId: school });
    const sa = await bearer(admin);
    const res = await call('GET', '/admin/stats/alerts?days=30', { headers: sa });
    expect(res.status).toBe(200);
    const body = await res.json<{
      totals: Record<string, number>;
      departments: { department: string }[];
      courses: { course_id: string }[];
    }>();
    expect(body.courses.map((c) => c.course_id)).toEqual([cid]);
    expect(body.departments).toEqual([
      expect.objectContaining({ department: '數學系', courses: 1, students: 1, alerted_students: 1, alerts: 2 }),
    ]);
    expect(body.totals).toMatchObject({ alerts: 2, alerted_students: 1 });
    expect(await errCode(await call('GET', `/admin/stats/alerts?school_id=${other}`, { headers: sa }))).toBe('admin.errForbiddenTarget');
    expect((await call('GET', '/admin/stats/alerts', { headers: lc.staffHeaders })).status).toBe(403);

    // The course is the school's it was imported for, and a sample is nobody's.
    const listed = async (h: Record<string, string>) =>
      (
        await (
          await call('GET', '/admin/stats/alerts?days=30', { headers: h })
        ).json<{ courses: { course_id: string; school_name: string }[] }>()
      ).courses;
    const otherAdmin = await bearer(await createUser({ role: 'admin', adminScope: 'school', schoolId: other }));
    await run(`UPDATE courses SET school_id = ? WHERE id = ?`, other, cid);
    expect(await listed(sa)).toEqual([]);
    const [there] = await listed(otherAdmin);
    expect(there).toMatchObject({ course_id: cid, school_name: `School ${other.slice(-8)}` });
    await run(`UPDATE courses SET school_id = NULL, is_sample = 1 WHERE id = ?`, cid);
    expect(await listed(sa)).toEqual([]);
    await run(`UPDATE courses SET is_sample = 0 WHERE id = ?`, cid);

    const csv = await call('GET', '/admin/stats/alerts/export?format=csv', { headers: sa });
    expect(csv.headers.get('Content-Type')).toContain('text/csv');
    const text = await csv.text();
    expect(text).toContain('數學系');
    expect(text).toContain('微積分');
    const xlsx = await call('GET', '/admin/stats/alerts/export?format=xlsx', { headers: sa });
    const files = unzipSync(new Uint8Array(await xlsx.arrayBuffer()));
    expect(strFromU8(files['xl/worksheets/sheet1.xml'] ?? new Uint8Array())).toContain('微積分');

    // An English-locale admin gets English headers and rule labels; course content passes through as given.
    await run(`UPDATE users SET locale = 'en' WHERE id = ?`, admin.id);
    const enText = await (await call('GET', '/admin/stats/alerts/export?format=csv', { headers: sa })).text();
    expect(enText).toContain(
      'School,Department,Course,Semester,Instructor,Students enrolled,Students flagged,Alerts,Consecutive absences,High absence rate',
    );
    expect(enText).toContain('Care sent,Resolved,Handled rate (%)');
    expect(enText).toContain('微積分');
  });
});
