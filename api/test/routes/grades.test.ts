import { d1 } from '../pg';
/** Weighted course grade (T-GRD-08, SDD §22.19): scheme, staff table, student view, export. */
import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import worker from '../../src/index';
import { DEFAULT_GRADE_CONFIG, type GradeComponent } from '../../src/schemas/grades';
import { attendanceFraction, combine } from '../../src/services/grades/grades';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';
import { liveCourse, type LiveCourse } from '../helpers/live';

const db = d1;
const T = 1_790_000_000_000;
const run = (q: string, ...args: unknown[]) =>
  db
    .prepare(q)
    .bind(...args)
    .run();

async function sheet(lc: LiveCourse, statuses: (string | null)[]) {
  const id = crypto.randomUUID();
  await run(
    `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, status_changed_at, flushed_at, created_by, created_at)
     VALUES (?, ?, 'S', 'quick', 'closed', 5, 10, ?, ?, ?, ?)`,
    id,
    lc.cid,
    T,
    T,
    lc.teacher.id,
    T,
  );
  for (const [i, st] of statuses.entries())
    if (st !== null)
      await run(
        `INSERT INTO attendance_records (attendance_id, user_id, status, updated_at) VALUES (?, ?, ?, ?)`,
        id,
        lc.students[i]?.id,
        st,
        T,
      );
}

/** Q8 (SDD §22.19): an exam counts once revealed; `revealed` defaults to true. Returns its id. */
async function exam(lc: LiveCourse, full: number, scores: (number | null)[], status = 'closed', revealed = true) {
  const id = crypto.randomUUID();
  await run(
    `INSERT INTO activities (id, course_id, kind, title, status, revealed, status_changed_at, flushed_at, created_by, created_at, updated_at)
     VALUES (?, ?, 'exam', 'E', ?, ?, ?, ?, ?, ?, ?)`,
    id,
    lc.cid,
    status,
    revealed ? 1 : 0,
    T,
    status === 'closed' ? T : null,
    lc.teacher.id,
    T,
    T,
  );
  await run(`INSERT INTO activity_items (id, activity_id, type, points) VALUES (?, ?, 'text', ?)`, crypto.randomUUID(), id, full);
  for (const [i, sc] of scores.entries()) {
    const u = lc.students[i]?.id ?? '';
    if (sc !== null)
      await run(
        `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status, total_score) VALUES (?, ?, 1, ?, ?, 'graded', ?)`,
        crypto.randomUUID(),
        id,
        `u:${u}`,
        u,
        sc,
      );
  }
  return id;
}

async function homework(lc: LiveCourse, submitted: boolean[]) {
  const id = crypto.randomUUID();
  await run(
    `INSERT INTO assignments (id, course_id, title, status, created_by, created_at, updated_at) VALUES (?, ?, 'HW', 'published', ?, ?, ?)`,
    id,
    lc.cid,
    lc.teacher.id,
    T,
    T,
  );
  for (const [i, done] of submitted.entries()) {
    if (!done) continue;
    const u = lc.students[i]?.id ?? '';
    const fid = crypto.randomUUID();
    await run(
      `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at)
       VALUES (?, ?, ?, 'assignment_submission', ?, 'application/pdf', 1, 'committed', ?, ?)`,
      fid,
      u,
      lc.cid,
      `k/${fid}`,
      T,
      T,
    );
    await run(`INSERT INTO assignment_submissions (assignment_id, user_id, file_id, submitted_at) VALUES (?, ?, ?, ?)`, id, u, fid, T);
  }
}

/** Intra-mode peer review: `scores[i]` is what student i received (out of 10), null = not rated. Returns its ids. */
async function peer(lc: LiveCourse, scores: (number | null)[]) {
  const id = crypto.randomUUID();
  const crit = crypto.randomUUID();
  await run(
    `INSERT INTO activities (id, course_id, kind, title, status, status_changed_at, flushed_at, created_by, created_at, updated_at)
     VALUES (?, ?, 'peer', 'P', 'closed', ?, ?, ?, ?, ?)`,
    id,
    lc.cid,
    T,
    T,
    lc.teacher.id,
    T,
    T,
  );
  await run(`INSERT INTO peer_criteria (id, activity_id, name, max_score) VALUES (?, ?, 'C', 10)`, crit, id);
  for (const [i, sc] of scores.entries())
    if (sc !== null)
      await run(
        `INSERT INTO peer_reviews (id, activity_id, run_no, reviewer_id, target_user_id, criterion_id, score, submitted_at)
         VALUES (?, ?, 1, ?, ?, ?, ?, ?)`,
        crypto.randomUUID(),
        id,
        lc.teacher.id,
        lc.students[i]?.id,
        crit,
        sc,
        T,
      );
  return { id, crit };
}

interface Body {
  rev: number;
  weights: Record<GradeComponent, number>;
  attendance: { late_credit: number; leave_credit: number | null };
  visible_to_students: boolean;
}
const scheme = (over: Partial<Body> = {}): Body => ({
  rev: 0,
  weights: { attendance: 20, answer_rate: 0, correct_rate: 0, exam: 40, homework: 20, peer: 20 },
  attendance: { late_credit: 50, leave_credit: null },
  visible_to_students: false,
  ...over,
});

interface GradesBody {
  components: { key: GradeComponent; weight: number; available: boolean }[];
  results: { user_id: string; scores: Record<GradeComponent, number | null>; total: number | null }[];
  next_cursor: string | null;
}

describe('pure scoring', () => {
  it('credits late / leave per the rules; excused leave leaves the denominator', () => {
    const c = { on_time: 2, late: 1, absent: 1, leave: 1 };
    expect(attendanceFraction(c, { late_credit: 50, leave_credit: null })).toBe(0.625); // 2.5 / 4
    expect(attendanceFraction(c, { late_credit: 100, leave_credit: 0 })).toBe(0.6); // 3 / 5
    expect(attendanceFraction(c, { late_credit: 0, leave_credit: 100 })).toBe(0.6);
    expect(attendanceFraction({ on_time: 0, late: 0, absent: 0, leave: 2 }, { late_credit: 0, leave_credit: null })).toBeNull();
  });

  it('rescales over available components; missing student values count as 0', () => {
    const cfg = { ...DEFAULT_GRADE_CONFIG, weights: { attendance: 50, answer_rate: 25, correct_rate: 0, exam: 25, homework: 0, peer: 0 } };
    const scores = { attendance: 0.8, answer_rate: null, correct_rate: 1, exam: 0.6, homework: 1, peer: 1 };
    expect(combine(cfg, new Set(['attendance', 'answer_rate', 'exam']), scores)).toBe(55); // (40 + 0 + 15) / 100
    expect(combine(cfg, new Set(['attendance']), scores)).toBe(80);
    expect(combine(cfg, new Set(), scores)).toBeNull();
  });
});

describe('grade routes', () => {
  it('default scheme, validation, optimistic lock and archived courses', async () => {
    const lc = await liveCourse(1);
    const got = await (await call('GET', `/courses/${lc.cid}/grade-scheme`, { headers: lc.staffHeaders })).json<Body>();
    expect(got).toMatchObject({ ...DEFAULT_GRADE_CONFIG, visible_to_students: false, rev: 0 });

    const bad = await call('PUT', `/courses/${lc.cid}/grade-scheme`, {
      body: scheme({ weights: { ...scheme().weights, exam: 10 } }),
      headers: lc.staffHeaders,
    });
    expect(bad.status).toBe(400);
    expect(JSON.stringify(await bad.json())).toContain('grades.validation.weightsTotal');

    const put = await call('PUT', `/courses/${lc.cid}/grade-scheme`, { body: scheme(), headers: lc.staffHeaders });
    expect(put.status).toBe(200);
    expect(await put.json()).toMatchObject({ rev: 1, attendance: { late_credit: 50, leave_credit: null } });
    const stale = await call('PUT', `/courses/${lc.cid}/grade-scheme`, { body: scheme(), headers: lc.staffHeaders });
    expect(await errCode(stale)).toBe('common.errConflict');
    expect((await call('PUT', `/courses/${lc.cid}/grade-scheme`, { body: scheme({ rev: 1 }), headers: lc.staffHeaders })).status).toBe(200);

    await call('POST', `/courses/${lc.cid}/archive`, { headers: lc.staffHeaders });
    const archived = await call('PUT', `/courses/${lc.cid}/grade-scheme`, { body: scheme({ rev: 2 }), headers: lc.staffHeaders });
    expect(await errCode(archived)).toBe('courses.errArchived');
  });

  it('combines attendance, exams, homework and peer reviews per the scheme', async () => {
    const lc = await liveCourse(3);
    // Student 0: on time, late, leave → (1 + 0.5) / 2 with leave excused. Student 2 joined late: one record only.
    await sheet(lc, ['on_time', 'late', null]);
    await sheet(lc, ['late', 'absent', 'on_time']);
    await sheet(lc, ['leave', 'absent', null]);
    await exam(lc, 10, [8, 5, null]); // student 2 never handed in
    await exam(lc, 20, [20, 10, 10]);
    await exam(lc, 10, [0, 0, 0], 'ready'); // not closed: ignored
    await exam(lc, 10, [0, 0, 0], 'closed', false); // closed but not revealed yet: ignored (Q8)
    await homework(lc, [true, false, true]);
    await homework(lc, [true, false, false]);
    await peer(lc, [9, 6, null]);
    await call('PUT', `/courses/${lc.cid}/grade-scheme`, { body: scheme(), headers: lc.staffHeaders });

    const res = await call('GET', `/courses/${lc.cid}/grades`, { headers: lc.staffHeaders });
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    const body = await res.json<GradesBody>();
    expect(body.components).toEqual([
      { key: 'attendance', weight: 20, available: true },
      { key: 'exam', weight: 40, available: true },
      { key: 'homework', weight: 20, available: true },
      { key: 'peer', weight: 20, available: true },
    ]);
    const [a, b, c] = body.results;
    expect(a?.scores).toMatchObject({ attendance: 0.75, exam: 0.9, homework: 1, peer: 0.9 });
    expect(a?.total).toBe(89); // 20·.75 + 40·.9 + 20·1 + 20·.9
    expect(b?.scores).toMatchObject({ attendance: 0.1667, exam: 0.5, homework: 0, peer: 0.6 });
    expect(c?.scores).toMatchObject({ attendance: 1, exam: 0.25, homework: 0.5, peer: null });
    expect(c?.total).toBe(40); // 20 + 10 + 10 + 0
  });

  it('attendance does not count for a student whose every sheet is an excused leave', async () => {
    const lc = await liveCourse(3);
    // Student 0: only on leave. Student 1: only absent. Student 2: on leave once, present once.
    await sheet(lc, ['leave', 'absent', 'leave']);
    await sheet(lc, ['leave', 'absent', 'on_time']);
    await exam(lc, 10, [8, 8, 8]);
    const weights = { ...scheme().weights, attendance: 40, exam: 60, homework: 0, peer: 0 };
    const grades = async (over: Partial<Body>) => {
      const put = await call('PUT', `/courses/${lc.cid}/grade-scheme`, {
        body: scheme({ weights, visible_to_students: true, ...over }),
        headers: lc.staffHeaders,
      });
      expect(put.status).toBe(200);
      const table = await (await call('GET', `/courses/${lc.cid}/grades`, { headers: lc.staffHeaders })).json<GradesBody>();
      const own = await call('GET', `/courses/${lc.cid}/me/grade`, { headers: await bearer(lc.students[0] ?? lc.teacher) });
      return { table, mine: await own.json<GradesBody & { scores: Record<GradeComponent, number | null>; total: number }>() };
    };

    const excused = await grades({ rev: 0 });
    expect(excused.table.results.map((r) => [r.scores.attendance, r.total])).toEqual([
      [null, 80], // the exam alone
      [0, 48],
      [1, 88],
    ]);
    // The course has attendance, so the table keeps its column; the student is told that it does not count for them.
    expect(excused.table.components[0]).toEqual({ key: 'attendance', weight: 40, available: true });
    expect(excused.mine.components[0]).toEqual({ key: 'attendance', weight: 40, available: false });
    expect([excused.mine.scores.attendance, excused.mine.total]).toEqual([null, 80]);

    // Leave that counts for something still counts.
    const counted = await grades({ rev: 1, attendance: { late_credit: 50, leave_credit: 0 } });
    expect(counted.table.results[0]).toMatchObject({ scores: { attendance: 0 }, total: 48 });
    expect(counted.mine.components[0]).toMatchObject({ available: true });
  });

  it('attendance does not count for a student who joined after the last sheet', async () => {
    const lc = await liveCourse(2);
    await sheet(lc, ['on_time', null]);
    await exam(lc, 10, [8, 8]);
    const weights = { ...scheme().weights, attendance: 40, exam: 60, homework: 0, peer: 0 };
    // Whatever leave counts for: they have no sheet at all.
    const body = scheme({ weights, visible_to_students: true, attendance: { late_credit: 100, leave_credit: 0 } });
    expect((await call('PUT', `/courses/${lc.cid}/grade-scheme`, { body, headers: lc.staffHeaders })).status).toBe(200);
    const table = await (await call('GET', `/courses/${lc.cid}/grades`, { headers: lc.staffHeaders })).json<GradesBody>();
    expect(table.results.map((r) => [r.scores.attendance, r.total])).toEqual([
      [1, 88],
      [null, 80],
    ]);
    const own = await call('GET', `/courses/${lc.cid}/me/grade`, { headers: await bearer(lc.students[1] ?? lc.teacher) });
    expect(await own.json()).toMatchObject({ components: [{ key: 'attendance', available: false }, { key: 'exam' }], total: 80 });
  });

  /** The staff table's scores, by student in seat order. */
  const scoresOf = async (lc: LiveCourse) => {
    await call('PUT', `/courses/${lc.cid}/grade-scheme`, { body: scheme(), headers: lc.staffHeaders });
    const body = await (await call('GET', `/courses/${lc.cid}/grades`, { headers: lc.staffHeaders })).json<GradesBody>();
    return body.results.map((r) => r.scores);
  };
  const rating = (lc: LiveCourse, p: { id: string; crit: string }, over: { run?: number; reviewer?: string; score: number }) =>
    run(
      `INSERT INTO peer_reviews (id, activity_id, run_no, reviewer_id, target_user_id, criterion_id, score, submitted_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
      crypto.randomUUID(),
      p.id,
      over.run ?? 1,
      over.reviewer ?? lc.students[1]?.id,
      lc.students[0]?.id,
      p.crit,
      over.score,
      T,
    );

  it.each([
    [
      'of an auditing student',
      async (lc: LiveCourse, p: { id: string; crit: string }) => {
        await run(`UPDATE course_members SET auditing = 1 WHERE course_id = ? AND user_id = ?`, lc.cid, lc.students[1]?.id);
        await rating(lc, p, { score: 1 });
      },
    ],
    [
      'from before the review was cleared',
      async (lc: LiveCourse, p: { id: string; crit: string }) => {
        await rating(lc, p, { score: 1 });
        await run(`UPDATE activities SET run_no = 2 WHERE id = ?`, p.id);
        await rating(lc, p, { run: 2, score: 9 });
      },
    ],
    [
      'on a criterion that is no longer rated',
      async (lc: LiveCourse, p: { id: string; crit: string }) => {
        const off = crypto.randomUUID();
        await run(`INSERT INTO peer_criteria (id, activity_id, name, max_score, rating_enabled) VALUES (?, ?, 'Off', 10, 0)`, off, p.id);
        await rating(lc, { ...p, crit: off }, { score: 1 });
      },
    ],
  ] as const)('a peer rating %s moves nobody’s grade', async (_what, add) => {
    const lc = await liveCourse(2);
    const p = await peer(lc, [9]);
    await add(lc, p);
    expect((await scoresOf(lc))[0]?.peer).toBe(0.9);
  });

  it('what a group received in peer review counts for the members it had then, and for nobody else', async () => {
    const lc = await liveCourse(3);
    const p = await peer(lc, []);
    const group = crypto.randomUUID();
    // Students 0 and 1 presented; student 2 is in the group only since, so the snapshot does not name them.
    await run(`INSERT INTO groups (id, course_id, name, created_at) VALUES (?, ?, 'G', ?)`, group, lc.cid, T);
    for (const s of lc.students)
      await run(`INSERT INTO group_members (group_id, user_id, course_id) VALUES (?, ?, ?)`, group, s.id, lc.cid);
    for (const s of lc.students.slice(0, 2))
      await run(
        `INSERT INTO activity_group_snapshots (activity_id, run_no, group_id, group_name, user_id) VALUES (?, 1, ?, 'G', ?)`,
        p.id,
        group,
        s.id,
      );
    for (const [reviewer, score] of [
      [lc.teacher.id, 8],
      [lc.students[2]?.id, 6],
    ])
      await run(
        `INSERT INTO peer_reviews (id, activity_id, run_no, reviewer_id, target_group_id, criterion_id, score, submitted_at) VALUES (?, ?, 1, ?, ?, ?, ?, ?)`,
        crypto.randomUUID(),
        p.id,
        reviewer,
        group,
        p.crit,
        score,
        T,
      );
    expect((await scoresOf(lc)).map((x) => x.peer)).toEqual([0.7, 0.7, null]);
  });

  it('full marks of an exam that draws questions are those of one paper, not of the whole pool', async () => {
    const lc = await liveCourse(2);
    const id = await exam(lc, 4, [8, 10]); // the fixed question, 4 points
    await run(`UPDATE activities SET settings_json = ? WHERE id = ?`, JSON.stringify({ draw_groups: [{ key: 'g1', pick: 2 }] }), id);
    for (let i = 0; i < 5; i++)
      await run(
        `INSERT INTO activity_items (id, activity_id, type, points, draw_group, sort) VALUES (?, ?, 'text', 3, 'g1', ?)`,
        crypto.randomUUID(),
        id,
        i + 1,
      );
    expect((await scoresOf(lc)).map((x) => x.exam)).toEqual([0.8, 1]); // of 4 + 2 × 3
  });

  it('a paper from before the exam was cleared and played again does not count', async () => {
    const lc = await liveCourse(2);
    const id = await exam(lc, 10, [9, 9]);
    const [a] = lc.students;
    await run(`UPDATE activities SET run_no = 2 WHERE id = ?`, id);
    await run(
      `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status, total_score) VALUES (?, ?, 2, ?, ?, 'graded', 4)`,
      crypto.randomUUID(),
      id,
      `u:${a?.id}`,
      a?.id,
    );
    expect((await scoresOf(lc)).map((x) => x.exam)).toEqual([0.4, 0]);
  });

  it('drops components without data and pages by seat', async () => {
    const lc = await liveCourse(2);
    await sheet(lc, ['on_time', 'absent']);
    const page = await (await call('GET', `/courses/${lc.cid}/grades?limit=1`, { headers: lc.staffHeaders })).json<GradesBody>();
    // Default scheme: attendance 40, answer_rate 30, exam 30 — only attendance has data.
    expect(page.components.map((x) => [x.key, x.available])).toEqual([
      ['attendance', true],
      ['answer_rate', false],
      ['exam', false],
    ]);
    expect(page.results.map((r) => r.total)).toEqual([100]);
    const next = await (
      await call('GET', `/courses/${lc.cid}/grades?limit=1&cursor=${page.next_cursor}`, { headers: lc.staffHeaders })
    ).json<GradesBody>();
    expect(next.results.map((r) => [r.user_id, r.total])).toEqual([[lc.students[1]?.id, 0]]);
  });

  it('students see only their own grade, and only once the course shows it', async () => {
    const lc = await liveCourse(2);
    await sheet(lc, ['on_time', 'absent']);
    const [s0] = lc.students;
    if (!s0) throw new Error('no student');
    const me = async () => call('GET', `/courses/${lc.cid}/me/grade`, { headers: await bearer(s0) });
    expect(await errCode(await me())).toBe('grades.errHidden');
    await call('PUT', `/courses/${lc.cid}/grade-scheme`, { body: scheme({ visible_to_students: true }), headers: lc.staffHeaders });
    const res = await me();
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ total: 100, scores: { attendance: 1 } });
    // Staff have no "own" grade; outsiders do not see the course.
    expect((await call('GET', `/courses/${lc.cid}/me/grade`, { headers: lc.staffHeaders })).status).toBe(403);
    expect((await call('GET', `/courses/${lc.cid}/me/grade`, { headers: await bearer(await createUser()) })).status).toBe(404);
  });

  it('exports weighted_grades as CSV with percentages', async () => {
    const lc = await liveCourse(2);
    await sheet(lc, ['on_time', 'late']);
    await call('PUT', `/courses/${lc.cid}/grade-scheme`, {
      body: scheme({ weights: { attendance: 60, answer_rate: 0, correct_rate: 0, exam: 40, homework: 0, peer: 0 } }),
      headers: lc.staffHeaders,
    });
    const created = await (
      await call('POST', `/courses/${lc.cid}/exports`, {
        body: { kind: 'weighted_grades' },
        headers: lc.staffHeaders,
        env: testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue }),
      })
    ).json<{ id: string }>();
    const batch = createMessageBatch('unicou-export', [
      { id: crypto.randomUUID(), timestamp: new Date(), attempts: 1, body: { type: 'export', job_id: created.id } },
    ]);
    await worker.queue(batch, env, createExecutionContext());
    const dl = await call('GET', `/exports/${created.id}/download`, { headers: lc.staffHeaders });
    expect(dl.status).toBe(200);
    const text = await dl.text();
    expect(text).toContain('座號,學號,姓名,出席（60%）,考卷（40%，未納入）,平時成績');
    expect(text).toMatch(/,100,,100\r\n/);
    expect(text).toMatch(/,50,,50\r\n/);
  });
});
