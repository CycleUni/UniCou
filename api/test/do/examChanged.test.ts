/** Exams and grades over the course socket (docs/02-SDD.md 9.4.5): who is told what, one DO call per write, coalescing bounds. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { notifyContent } from '../../src/services/live/liveClient';
import { studentScoreTargets } from '../../src/services/exams/liveExams';
import { call, testEnv } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { connect, drainAlarms, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';
import { d1 } from '../pg';

async function open(lc: LiveCourse, user: { id: string }) {
  const socket = (await connect(lc, user)).socket;
  if (socket === null) throw new Error('no socket');
  socket.send('hello', {});
  await socket.next('snapshot');
  return socket;
}

type Sock = Awaited<ReturnType<typeof open>>;
type Data = Record<string, unknown>;
const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));
const of = (s: Sock, type: string) => s.messages.filter((m) => m.type === type).map((m) => m.data as Data);
/** The first `course.changed` of this scope heard so far or next (earlier hints of other scopes are skipped). */
async function hint(s: Sock, scope: string): Promise<Data> {
  for (let i = 0; i < 100; i++) {
    const m = of(s, 'course.changed').find((d) => d.scope === scope);
    if (m !== undefined) return m;
    await wait(50);
  }
  throw new Error(`no ${scope} hint`);
}
const revOf = async (id: string) =>
  (await d1.prepare(`SELECT rev FROM activities WHERE id = ?`).bind(id).first<{ rev: number }>())?.rev ?? 0;

/** An environment whose Durable Object lookups are counted. */
function counted() {
  const ns = env.UNICOU_COURSE_LIVE;
  const n = { gets: 0 };
  const wrapped = {
    idFromName: (name: string) => ns.idFromName(name),
    get: (id: DurableObjectId) => {
      n.gets++;
      return ns.get(id);
    },
  } as unknown as typeof ns;
  return { n, env: testEnv({ UNICOU_COURSE_LIVE: wrapped }) };
}

interface Exam {
  id: string;
  rev: number;
  items: { id: string; options: { id: string; label: string }[] }[];
}
const ESSAY = { type: 'text', prompt: 'Why?', points: 10 };
const SINGLE = { type: 'single', prompt: 'Pick', points: 4, options: [{ label: 'A', is_correct: true }, { label: 'B' }] };

async function createExam(lc: LiveCourse, items: unknown[] = [ESSAY]): Promise<Exam> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Midterm', items },
    headers: lc.staffHeaders,
  });
  if (res.status !== 201) throw new Error(`createExam ${res.status} ${await res.text()}`);
  return res.json();
}

/** Opens the exam, every student hands in an essay, settles it. */
async function sit(lc: LiveCourse, q: Exam, answers: (i: number) => unknown[]) {
  await playQuestion(lc, q as unknown as Question);
  for (const [i, s] of lc.students.entries()) {
    const res = await call('POST', `/activities/${q.id}/submission`, {
      body: { answers: answers(i) },
      headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(res.status).toBe(200);
  }
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders, body: { force: true } })).status).toBe(200);
  await drainAlarms(lc.stub);
}

const essay = (q: Exam, i: number) => [{ item_id: q.items[0]?.id ?? '', answer: { text: `essay ${i}` } }];
const responseOf = (q: Exam, s: TestUser, item = 0) =>
  d1
    .prepare(`SELECT id, grade_rev FROM responses WHERE user_id = ? AND item_id = ?`)
    .bind(s.id, q.items[item]?.id)
    .first<{ id: string; grade_rev: number }>();
const reveal = (lc: LiveCourse, q: Exam, revealed = true) =>
  call('PATCH', `/activities/${q.id}/live`, { body: { revealed }, headers: lc.staffHeaders });

async function sat(n: number) {
  const lc = await liveCourse(n);
  const q = await createExam(lc);
  await sit(lc, q, (i) => essay(q, i));
  return { lc, q };
}

describe('grading one response', () => {
  it('staff get the row (score, rev, who, new total) at once; a student hears nothing until the exam shows scores; one DO call', async () => {
    const { lc, q } = await sat(2);
    const [a, b] = lc.students as [TestUser, TestUser];
    const staff = await open(lc, lc.teacher);
    const sa = await open(lc, a);
    const sb = await open(lc, b);
    const r = await responseOf(q, a);
    const c = counted();
    const res = await call('PATCH', `/responses/${r?.id}/grade`, {
      body: { score: 7, rev: r?.grade_rev },
      headers: lc.staffHeaders,
      env: c.env,
    });
    expect(res.status).toBe(200);
    expect(c.n.gets).toBe(1);
    const d = (await staff.next('grade.changed')).data as Data;
    expect(d).toMatchObject({ course_id: lc.cid, id: q.id, op: 'grade', author_id: lc.teacher.id });
    expect(d.rows).toEqual([
      {
        response_id: r?.id,
        item_id: q.items[0]?.id,
        user_id: a.id,
        score: 7,
        graded_by: lc.teacher.id,
        graded_at: expect.any(Number) as number,
        grade_rev: 1,
        total_score: 7,
      },
    ]);
    await wait(200);
    for (const s of [sa, sb]) expect(s.messages.filter((m) => ['grade.changed', 'course.changed'].includes(m.type))).toEqual([]);
    // Revealed: only the graded student is told (a hint, no score), never the other one.
    expect((await reveal(lc, q)).status).toBe(200);
    await sa.next('course.changed');
    await sb.next('course.changed'); // the reveal itself: students read their exam and grade
    const r2 = await responseOf(q, b);
    await call('PATCH', `/responses/${r2?.id}/grade`, { body: { score: 3, rev: r2?.grade_rev }, headers: lc.staffHeaders });
    const hint = (await sb.next('course.changed')).data as Data;
    expect(hint).toEqual({ course_id: lc.cid, scope: 'grades', id: q.id });
    await wait(200);
    expect(of(sa, 'course.changed')).toHaveLength(1); // only the reveal
    for (const s of [sa, sb]) expect(JSON.stringify(s.messages.filter((m) => m.type === 'course.changed'))).not.toMatch(/score|essay/);
    expect(of(sb, 'grade.changed')).toEqual([]);
  });
});

describe('bulk grading', () => {
  it('is one hint to staff (not a row event), one DO call, and only the graded students are told once scores are shown', async () => {
    const { lc, q } = await sat(3);
    const [a, b, c3] = lc.students as [TestUser, TestUser, TestUser];
    const staff = await open(lc, lc.teacher);
    const sa = await open(lc, a);
    const sb = await open(lc, b);
    const sc = await open(lc, c3);
    await reveal(lc, q);
    for (const s of [sa, sb, sc]) await s.next('course.changed');
    const ra = await responseOf(q, a);
    const rb = await responseOf(q, b);
    const c = counted();
    const res = await call('POST', `/activities/${q.id}/grades:bulk`, {
      body: {
        item_id: q.items[0]?.id,
        grades: [
          { response_id: ra?.id, score: 5, rev: 0 },
          { response_id: rb?.id, score: 6, rev: 0 },
        ],
      },
      headers: lc.staffHeaders,
      env: c.env,
    });
    expect(res.status).toBe(200);
    expect(c.n.gets).toBe(1);
    expect(await hint(staff, 'exam_grading')).toEqual({ course_id: lc.cid, scope: 'exam_grading', id: q.id });
    await sa.next('course.changed');
    await sb.next('course.changed');
    await wait(200);
    expect(of(sc, 'course.changed')).toHaveLength(1); // only the reveal
    expect(of(staff, 'grade.changed')).toEqual([]);
  });

  it('a stale batch changes nothing and tells nobody', async () => {
    const { lc, q } = await sat(1);
    const [a] = lc.students as [TestUser];
    const staff = await open(lc, lc.teacher);
    const ra = await responseOf(q, a);
    const res = await call('POST', `/activities/${q.id}/grades:bulk`, {
      body: { item_id: q.items[0]?.id, grades: [{ response_id: ra?.id, score: 5, rev: 9 }] },
      headers: lc.staffHeaders,
    });
    expect((await res.json<{ updated: number }>()).updated).toBe(0);
    await wait(200);
    expect(staff.messages.filter((m) => m.type === 'course.changed')).toEqual([]);
  });

  it('many bulks in a burst are a leading frame plus one merged trailing frame per scope for staff', async () => {
    const { lc, q } = await sat(1);
    const [a] = lc.students as [TestUser];
    const staff = await open(lc, lc.teacher);
    const ra = await responseOf(q, a);
    for (let rev = 0; rev < 5; rev++) {
      const res = await call('POST', `/activities/${q.id}/grades:bulk`, {
        body: { item_id: q.items[0]?.id, grades: [{ response_id: ra?.id, score: rev + 1, rev }] },
        headers: lc.staffHeaders,
      });
      expect(res.status).toBe(200);
    }
    await wait(POLICY.LIVE_CHANGED_COALESCE_MS + 600);
    const frames = of(staff, 'course.changed').filter((d) => d.scope === 'exam_grading');
    expect(frames.length).toBeLessThanOrEqual(2);
    expect(frames.length).toBeGreaterThanOrEqual(1);
  });
});

describe('who is told when scores move', () => {
  it('up to LIVE_USER_HINT_MAX people get their own hint; more than that is one hint for every student; unrevealed is nobody', () => {
    const ids = (n: number) => Array.from({ length: n }, (_, i) => `u${i}`);
    expect(studentScoreTargets('c', 'a', false, ids(5))).toEqual([]);
    expect(studentScoreTargets('c', 'a', true, [])).toEqual([]);
    expect(studentScoreTargets('c', 'a', true, ids(POLICY.LIVE_USER_HINT_MAX)).map((t) => t.to)).toEqual(
      ids(POLICY.LIVE_USER_HINT_MAX).map((i) => `user:${i}`),
    );
    const many = studentScoreTargets('c', 'a', true, ids(300));
    expect(many).toHaveLength(1);
    expect(many[0]).toMatchObject({ to: 'students', data: { scope: 'grades', id: 'a' } });
    // The same person twice is one hint.
    expect(studentScoreTargets('c', 'a', true, ['x', 'x'])).toHaveLength(1);
  });

  it('a text key change hints staff (exam_grading) and, once revealed, the students (grades)', async () => {
    const { lc, q } = await sat(1);
    const [a] = lc.students as [TestUser];
    const staff = await open(lc, lc.teacher);
    const s = await open(lc, a);
    const itemId = q.items[0]?.id ?? '';
    const rev = await revOf(q.id);
    const c = counted();
    const res = await call('PUT', `/activities/${q.id}/items/${itemId}/correct-text`, {
      body: { correct_text: 'essay 0', rev },
      headers: lc.staffHeaders,
      env: c.env,
    });
    expect(res.status).toBe(200);
    expect(c.n.gets).toBe(1);
    expect(await hint(staff, 'exam_grading')).toEqual({ course_id: lc.cid, scope: 'exam_grading', id: q.id });
    await wait(200);
    expect(of(s, 'course.changed')).toEqual([]); // not revealed: nothing to say
  });

  it('a correction hints staff and the corrected student once revealed; one DO call', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [TestUser, TestUser];
    const q = await createExam(lc, [SINGLE]);
    const pick = (label: string) => [
      { item_id: q.items[0]?.id ?? '', answer: { options: [q.items[0]?.options.find((o) => o.label === label)?.id] } },
    ];
    await sit(lc, q, (i) => pick(i === 0 ? 'A' : 'B'));
    await reveal(lc, q);
    const staff = await open(lc, lc.teacher);
    const sa = await open(lc, a);
    const sb = await open(lc, b);
    const change = { op: 'set_key', option_ids: [q.items[0]?.options.find((o) => o.label === 'B')?.id] };
    const prev = await call('POST', `/activities/${q.id}/items/${q.items[0]?.id}/corrections:preview`, {
      body: { change, override_manual: [] },
      headers: lc.staffHeaders,
    });
    const { digest } = await prev.json<{ digest: string }>();
    const c = counted();
    const res = await call('POST', `/activities/${q.id}/items/${q.items[0]?.id}/corrections`, {
      body: { change, reason: 'key was wrong', digest },
      headers: { ...lc.staffHeaders, 'Idempotency-Key': crypto.randomUUID() },
      env: c.env,
    });
    expect(res.status).toBe(200);
    expect(c.n.gets).toBe(1);
    expect(await hint(staff, 'exam_grading')).toMatchObject({ id: q.id });
    expect((await sa.next('course.changed')).data).toEqual({ course_id: lc.cid, scope: 'grades', id: q.id });
    expect((await sb.next('course.changed')).data).toEqual({ course_id: lc.cid, scope: 'grades', id: q.id });
  });
});

describe('the exam list', () => {
  it('a new exam is for staff; a title change of a played exam also reaches students; a delete reaches the students who listed it', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [TestUser];
    const staff = await open(lc, lc.teacher);
    const s = await open(lc, a);
    const c = counted();
    const made = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { kind: 'exam', title: 'E1', items: [ESSAY] },
      headers: lc.staffHeaders,
      env: c.env,
    });
    expect(made.status).toBe(201);
    expect(c.n.gets).toBe(1);
    const q = await made.json<Exam>();
    expect(await hint(staff, 'exams')).toEqual({ course_id: lc.cid, scope: 'exams', id: q.id });
    await wait(200);
    expect(of(s, 'course.changed')).toEqual([]);
    await sit(lc, q, (i) => essay(q, i));
    await wait(POLICY.LIVE_CHANGED_COALESCE_MS + 300);
    const before = of(s, 'course.changed').length;
    const upd = await call('PUT', `/activities/${q.id}`, { body: { rev: await revOf(q.id), title: 'E1b' }, headers: lc.staffHeaders });
    expect(upd.status).toBe(200);
    await wait(200);
    expect(of(s, 'course.changed').length).toBe(before + 1);
    expect(of(s, 'course.changed').at(-1)).toEqual({ course_id: lc.cid, scope: 'exams', id: q.id });
    const del = await call('DELETE', `/activities/${q.id}`, { headers: lc.staffHeaders });
    expect(del.status).toBe(204);
    await wait(POLICY.LIVE_CHANGED_COALESCE_MS + 300);
    expect(of(s, 'course.changed').length).toBeGreaterThan(before + 1);
  });

  it('only exams: another kind of activity says nothing on this scope', async () => {
    const lc = await liveCourse(0);
    const staff = await open(lc, lc.teacher);
    const res = await call('POST', `/courses/${lc.cid}/activities`, {
      body: {
        kind: 'question',
        title: 'Q',
        items: [{ type: 'single', prompt: 'x', options: [{ label: 'A', is_correct: true }, { label: 'B' }] }],
      },
      headers: lc.staffHeaders,
    });
    expect(res.status).toBe(201);
    await wait(200);
    expect(of(staff, 'course.changed').filter((d) => d.scope === 'exams')).toEqual([]);
  });
});

describe('windows of one scope never mix meanings', () => {
  it('an exam edit and a reveal inside one window: the student still hears both (exams, then grades)', async () => {
    const { lc, q } = await sat(1);
    const [a] = lc.students as [TestUser];
    const staff = await open(lc, lc.teacher);
    const s = await open(lc, a);
    await wait(POLICY.LIVE_CHANGED_COALESCE_MS + 300);
    const rev = await revOf(q.id);
    expect((await call('PUT', `/activities/${q.id}`, { body: { rev, title: 'Renamed' }, headers: lc.staffHeaders })).status).toBe(200);
    expect(
      (await call('PUT', `/activities/${q.id}`, { body: { rev: rev + 1, title: 'Renamed again' }, headers: lc.staffHeaders })).status,
    ).toBe(200);
    expect((await reveal(lc, q)).status).toBe(200);
    await wait(POLICY.LIVE_CHANGED_COALESCE_MS + 600);
    expect(of(s, 'course.changed').map((d) => d.scope)).toContain('grades');
    expect(of(s, 'course.changed').map((d) => d.scope)).toContain('exams');
    expect(of(staff, 'course.changed').map((d) => d.scope)).toContain('grades');
  });
});

describe('grade scheme', () => {
  it('saving the scheme hints staff and students (scope grades)', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [TestUser];
    const staff = await open(lc, lc.teacher);
    const s = await open(lc, a);
    const res = await call('PUT', `/courses/${lc.cid}/grade-scheme`, {
      body: {
        rev: 0,
        weights: { attendance: 40, answer_rate: 30, correct_rate: 0, exam: 30, homework: 0, peer: 0 },
        attendance: { late_credit: 100, leave_credit: 0 },
        visible_to_students: true,
      },
      headers: lc.staffHeaders,
    });
    expect(res.status).toBe(200);
    expect(await hint(staff, 'grades')).toMatchObject({ scope: 'grades' });
    expect(await hint(s, 'grades')).toMatchObject({ scope: 'grades' });
  });
});

describe('the Durable Object rule these writes are built around', () => {
  it('two hint scopes for one audience in one call reach a socket once (so no write may send two)', async () => {
    const lc = await liveCourse(0);
    const staff = await open(lc, lc.teacher);
    await notifyContent(env, lc.cid, 'course.changed', [
      { to: 'staff', data: { course_id: lc.cid, scope: 'grades' } },
      { to: 'staff', data: { course_id: lc.cid, scope: 'exam_grading' } },
    ]);
    await staff.next('course.changed');
    await wait(200);
    expect(of(staff, 'course.changed').map((d) => d.scope)).toEqual(['grades']);
  });
});
