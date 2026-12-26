import { d1 } from '../pg';
/**
 * What a student sees of an exam after it (`exam.review`) and the score right after handing in (`exam.score_on_submit`),
 * SDD §22.94: every path to a student, before and after publishing.
 */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { POLICY } from '../../src/lib/policy';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  advance,
  answer,
  clock,
  connect,
  createQuestion,
  drainAlarms,
  hello,
  liveCourse,
  opt,
  playQuestion,
  uploadFile,
  type LiveCourse,
  type Question,
} from '../helpers/live';

type Json = Record<string, unknown>;
const json = async (r: Response, status = 200): Promise<Json> => {
  expect(r.status, await r.clone().text()).toBe(status);
  return r.json();
};
const get = async (path: string, s: TestUser) => json(await call('GET', path, { headers: await bearer(s) }));
const staff = async (lc: LiveCourse, method: string, path: string, body?: Json) =>
  call(method, path, { ...(body === undefined ? {} : { body }), headers: await bearer(lc.teacher) });
const items = [
  {
    type: 'single',
    prompt: 'PROMPT-ONE',
    points: 2,
    options: [{ label: 'OPTION-RIGHT', is_correct: true }, { label: 'OPTION-WRONG' }],
  },
  { type: 'text', prompt: 'PROMPT-TWO', points: 3 },
];
async function create(lc: LiveCourse, exam: Json, over: Json = {}): Promise<Question> {
  const body = { kind: 'exam', title: 'Midterm', duration_sec: 1800, items, exam, ...over };
  return (await json(await staff(lc, 'POST', `/courses/${lc.cid}/activities`, body), 201)) as unknown as Question;
}
const item = (q: Question, i: number) => q.items[i]?.id ?? '';
const answers = (q: Question, label = 'OPTION-WRONG') => [
  { item_id: item(q, 0), answer: { options: [q.items[0]?.options.find((o) => o.label === label)?.id ?? ''] } },
  { item_id: item(q, 1), answer: { text: 'MY-ESSAY' } },
];
const handIn = async (q: Question, s: TestUser, list: unknown[]) =>
  json(
    await call('POST', `/activities/${q.id}/submission`, {
      body: { answers: list },
      headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
    }),
  );
const settle = async (lc: LiveCourse, q: Question) => {
  await json(await staff(lc, 'POST', `/activities/${q.id}/close`));
  await drainAlarms(lc.stub);
};
const publish = async (lc: LiveCourse, q: Question) => json(await staff(lc, 'PATCH', `/activities/${q.id}/live`, { revealed: true }));
const gradeText = async (lc: LiveCourse, q: Question, s: TestUser, score: number) => {
  const r = await d1
    .prepare(`SELECT id, grade_rev FROM responses WHERE activity_id = ? AND user_id = ? AND item_id = ?`)
    .bind(q.id, s.id, item(q, 1))
    .first<{ id: string; grade_rev: number }>();
  await json(await staff(lc, 'PATCH', `/responses/${r?.id}/grade`, { score, rev: r?.grade_rev }));
};
/** Everything this student can read that may carry something of the exam, as one text. */
async function everything(lc: LiveCourse, q: Question, s: TestUser): Promise<string> {
  const paths = [
    `/activities/${q.id}`,
    `/activities/${q.id}/exam-entry`,
    `/activities/${q.id}/my-response`,
    `/activities/${q.id}/draft`,
    `/activities/${q.id}/stats`,
    `/activities/${q.id}/corrections`,
    `/courses/${lc.cid}/activities`,
    `/courses/${lc.cid}/live`,
    `/courses/${lc.cid}/me/stats`,
    `/courses/${lc.cid}/my-calibration`,
    '/me/home',
    '/me/review/queue',
    '/me/review/book',
  ];
  let all = '';
  for (const p of paths) all += `\n${p} ${await (await call('GET', p, { headers: await bearer(s) })).text()}`;
  return all;
}
const SECRETS = ['PROMPT-ONE', 'PROMPT-TWO', 'OPTION-RIGHT', 'OPTION-WRONG', 'MY-ESSAY'];
const file = (lc: LiveCourse, name: string) =>
  uploadFile(lc, lc.teacher, 'explanation', new Uint8Array([0x25, 0x50, 0x44, 0x46, 0x2d]), 'application/pdf', name);
const download = async (f: string, s: TestUser) => (await call('POST', `/uploads/${f}/download-url`, { headers: await bearer(s) })).status;

describe("review: 'score'", () => {
  it('12: nothing of the questions or their answers after the hand-in, on any path, before or after publishing', async () => {
    const lc = await liveCourse(2);
    const [s = lc.teacher, writing = lc.teacher] = lc.students;
    const q = await create(lc, { review: 'score' });
    const socket = (await connect(lc, s)).socket;
    await hello(socket);
    if (!socket) throw new Error('socket');
    await playQuestion(lc, q);
    expect(JSON.stringify(await get(`/activities/${q.id}`, s))).toContain('PROMPT-ONE');
    await get(`/activities/${q.id}`, writing);
    await handIn(q, s, answers(q));
    const from = socket.messages.length;
    const none = async (when: string) => {
      const all = await everything(lc, q, s);
      for (const secret of [...SECRETS, item(q, 0)]) expect(all, `${secret} ${when}`).not.toContain(secret);
      expect(await get(`/activities/${q.id}`, s)).toMatchObject({ items: [], exam: { review: 'score' } });
      expect(await get(`/activities/${q.id}/my-response`, s)).toMatchObject({ review: 'score', results: [] });
    };
    await none('handed in, open');
    // The others still write.
    expect(JSON.stringify(await get(`/activities/${q.id}`, writing))).toContain('PROMPT-ONE');
    await settle(lc, q);
    await none('closed');
    await gradeText(lc, q, s, 3);
    expect((await get(`/activities/${q.id}/my-response`, s)).submission).not.toHaveProperty('total_score');
    await publish(lc, q);
    advance(1000);
    await none('published');
    const { submission } = await get(`/activities/${q.id}/my-response`, s);
    expect(submission).toMatchObject({ status: 'graded', total_score: 3 });
    expect(submission).not.toHaveProperty('auto_score');
    expect(submission).not.toHaveProperty('manual_score');
    expect(await get(`/activities/${q.id}/stats`, s)).toMatchObject({ source: 'none', stats: null });
    const pushed = socket.messages.slice(from);
    expect(pushed.filter((m) => m.type === 'stats.update')).toHaveLength(0);
    for (const secret of [...SECRETS, item(q, 0)]) expect(JSON.stringify(pushed), secret).not.toContain(secret);
    // Staff see what they always did.
    const theirs = JSON.stringify(await json(await staff(lc, 'GET', `/activities/${q.id}`)));
    expect(theirs).toContain('OPTION-RIGHT');
    socket.ws.close();
  });

  it('is withheld as soon as the time is over, handed in or not', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await create(lc, { review: 'score', timing: 'personal' });
    await playQuestion(lc, q);
    await get(`/activities/${q.id}`, s);
    advance(1800_000 + 60_000);
    expect(await everything(lc, q, s)).not.toContain('PROMPT-ONE');
  });

  it('12: the personal export keeps the own answers, without questions and without marks', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const marks: Record<string, Json[]> = {};
    for (const review of ['full', 'paper', 'score']) {
      const q = await create(lc, { review }, { title: review });
      await playQuestion(lc, q);
      await handIn(q, s, answers(q, 'OPTION-RIGHT'));
      await settle(lc, q);
      await gradeText(lc, q, s, 1);
      await publish(lc, q);
      const out = await json(await call('POST', '/me/data-export', { headers: await bearer(s) }));
      const mine = Object.values(out)
        .filter(Array.isArray)
        .flat()
        .filter((x: Json) => x.activity_id === q.id && 'answer' in x) as Json[];
      expect(mine).toHaveLength(2);
      expect(JSON.stringify(mine)).toContain('MY-ESSAY');
      expect(JSON.stringify(out)).not.toContain('PROMPT-ONE');
      marks[review] = mine;
    }
    for (const x of marks.full ?? []) expect(x).toMatchObject({ score: expect.any(Number) as number, is_correct: x.is_correct });
    expect(marks.full?.some((x) => 'is_correct' in x)).toBe(true);
    for (const x of marks.paper ?? []) {
      expect(x).toHaveProperty('score');
      expect(x).not.toHaveProperty('is_correct');
    }
    for (const x of marks.score ?? []) {
      expect(x).not.toHaveProperty('score');
      expect(x).not.toHaveProperty('is_correct');
    }
  });

  it('12: a question’s files are closed after the hand-in; an explanation only opens with full', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    for (const [review, explained] of [
      ['full', 200],
      ['paper', 403],
      ['score', 403],
    ] as const) {
      const f = await file(lc, `${review}.pdf`);
      const q = await create(lc, { review }, { items: [{ ...items[0], explanation_file_id: f }, items[1]] });
      await playQuestion(lc, q);
      await handIn(q, s, answers(q));
      await settle(lc, q);
      await publish(lc, q);
      const got = await download(f, s);
      if (explained === 200) expect(got).toBe(200);
      else expect([403, 404], review).toContain(got);
    }
  });
});

describe("review: 'paper'", () => {
  it('the questions stay when the student’s own time is over while the exam goes on', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await create(lc, { review: 'paper', timing: 'personal' });
    await playQuestion(lc, q);
    await get(`/activities/${q.id}`, s);
    await handIn(q, s, answers(q));
    advance(31 * 60_000);
    expect(await get(`/activities/${q.id}`, s)).toMatchObject({
      status: 'closed',
      results_pending: true,
      items: [{ prompt: 'PROMPT-ONE' }, { prompt: 'PROMPT-TWO' }],
    });
  });

  it('12: questions and own answers stay; after publishing the scores, never what was right', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await create(lc, { review: 'paper' });
    await playQuestion(lc, q);
    await handIn(q, s, answers(q));
    await settle(lc, q);
    await gradeText(lc, q, s, 3);
    expect(await get(`/activities/${q.id}`, s)).toMatchObject({ items: [{ prompt: 'PROMPT-ONE' }, { prompt: 'PROMPT-TWO' }] });
    await publish(lc, q);
    const paper = await get(`/activities/${q.id}`, s);
    expect(paper).toMatchObject({ exam: { review: 'paper' }, my_submission: { total_score: 3, auto_score: 0, manual_score: 3 } });
    expect(JSON.stringify(paper)).not.toMatch(/"is_correct":(true|1|false|0)/);
    for (const it of paper.items as Json[]) expect(it.correct_text ?? null).toBeNull();
    const mine = await get(`/activities/${q.id}/my-response`, s);
    expect(mine.review).toBe('paper');
    const results = mine.results as Json[];
    expect(results.map((r) => r.score).sort()).toEqual([0, 3]);
    for (const r of results) expect(r).not.toHaveProperty('is_correct');
    const { stats } = await get(`/activities/${q.id}/stats`, s);
    for (const it of (stats as { items: Json[] }).items)
      expect(it).toMatchObject({ answered_count: 1, option_counts: {}, correct_count: null });
    expect(await get('/me/review/book', s)).toMatchObject({ total: 0, items: [] });
    const own = JSON.stringify(await get(`/courses/${lc.cid}/me/stats`, s));
    expect(own).not.toContain('PROMPT-ONE');
    // The same exam with full: what was wrong goes to the review book, so the empty one above means something.
    const open = await create(lc, {});
    await playQuestion(lc, open);
    await handIn(open, s, answers(open));
    await settle(lc, open);
    await publish(lc, open);
    expect(await get('/me/review/book', s)).toMatchObject({ total: 1 });
  });
});

describe('how many answers were right', () => {
  const weights = { attendance: 0, answer_rate: 0, correct_rate: 100, exam: 0, homework: 0, peer: 0 };
  const showGrade = async (lc: LiveCourse) =>
    json(
      await staff(lc, 'PUT', `/courses/${lc.cid}/grade-scheme`, {
        rev: 0,
        weights,
        attendance: { late_credit: 100, leave_credit: 0 },
        visible_to_students: true,
      }),
    );
  /** The student's own rate, their grade as they and as the staff see it, and the staff's statistics. */
  const numbers = async (lc: LiveCourse, s: TestUser) => {
    const own = await get(`/courses/${lc.cid}/me/stats`, s);
    const mine = await get(`/courses/${lc.cid}/me/grade`, s);
    const page = await json(await staff(lc, 'GET', `/courses/${lc.cid}/grades`));
    const [row = {}] = page.results as Json[];
    const { results } = await json(await staff(lc, 'GET', `/courses/${lc.cid}/stats/students`));
    const [counted = {}] = results as Json[];
    expect(row.total).toBe(mine.total);
    expect(row.scores).toEqual(mine.scores);
    expect(page.components).toEqual(mine.components);
    const [part = {}] = mine.components as Json[];
    return {
      answered: own.answered,
      correct: own.correct,
      rate: own.correct_rate,
      available: part.available,
      total: mine.total,
      staff: counted.correct_rate,
    };
  };

  it.each([
    ['full', { correct: 1, rate: 0.5, total: 50 }],
    ['paper', { correct: 1, rate: 1, total: 100 }],
    ['score', { correct: 1, rate: 1, total: 100 }],
  ])('review %s: an exam’s marks are in the student’s rate and grade only once published', async (review, published) => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    await showGrade(lc);
    const other = await createQuestion(lc);
    await playQuestion(lc, other);
    await answer(s, other, { options: [opt(other, 'B')] });
    await settle(lc, other);
    const q = await create(lc, { review });
    await playQuestion(lc, q);
    await handIn(q, s, answers(q));
    await settle(lc, q);

    const held = { answered: 3, correct: 1, rate: 1, available: true, total: 100, staff: 0.5 };
    expect(await numbers(lc, s)).toEqual(held);
    await publish(lc, q);
    expect(await numbers(lc, s)).toEqual({ ...held, ...published });
    // Taken back: what was read while it was out is not served again.
    await json(await staff(lc, 'PATCH', `/activities/${q.id}/live`, { revealed: false }));
    expect(await numbers(lc, s)).toEqual(held);
  });

  it('the grade has no correct rate while the only marks are of an unpublished exam', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    await showGrade(lc);
    const q = await create(lc, {});
    await playQuestion(lc, q);
    await handIn(q, s, answers(q, 'OPTION-RIGHT'));
    // Published early: nothing counts before the run settled.
    await publish(lc, q);
    await json(await staff(lc, 'POST', `/activities/${q.id}/close`));
    expect(await numbers(lc, s)).toMatchObject({ answered: 0, correct: 0, rate: null, available: false, total: null });
    await drainAlarms(lc.stub);
    expect(await numbers(lc, s)).toMatchObject({ answered: 2, correct: 1, rate: 1, available: true, total: 100 });
    await json(await staff(lc, 'PATCH', `/activities/${q.id}/live`, { revealed: false }));
    expect(await numbers(lc, s)).toEqual({ answered: 2, correct: 0, rate: null, available: false, total: null, staff: 1 });
  });
});

describe('handed in', () => {
  it('is said in the live state and every event of that student, whatever the review, and my-response names the revision', async () => {
    const lc = await liveCourse(2);
    const [s = lc.teacher, other = lc.teacher] = lc.students;
    for (const review of ['full', 'paper', 'score']) {
      const q = await create(lc, { review });
      await playQuestion(lc, q);
      const state = async (u: TestUser) =>
        ((await get(`/courses/${lc.cid}/live`, u)).activities as Json[]).find((x) => x.activity_id === q.id)?.handed_in;
      expect(await state(s)).toBe(false);
      await get(`/activities/${q.id}`, s);
      expect(await state(s)).toBe(false);
      const socket = (await connect(lc, s)).socket;
      await hello(socket);
      const { submission_id, rev } = await handIn(q, s, answers(q));
      expect(await state(s)).toBe(true);
      expect(await state(other)).toBe(false);
      await json(await staff(lc, 'PATCH', `/activities/${q.id}/live`, { show_names: true }));
      expect((await socket?.next('activity.updated'))?.data).toMatchObject({ activity_id: q.id, handed_in: true });
      socket?.ws.close();
      const paper = { submission_id, rev, submitted_at: expect.any(Number) as number };
      expect((await get(`/activities/${q.id}/my-response`, s)).submission).toMatchObject(paper);
      await settle(lc, q);
      expect((await get(`/activities/${q.id}/my-response`, s)).submission).toMatchObject(paper);
    }
  });

  it('includes a paper collected at the deadline', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await create(lc, { review: 'score', timing: 'personal' });
    await playQuestion(lc, q);
    await get(`/activities/${q.id}`, s);
    await json(await call('PUT', `/activities/${q.id}/draft`, { body: { seq: 1, answers: answers(q) }, headers: await bearer(s) }));
    const socket = (await connect(lc, s)).socket;
    await hello(socket);
    await drainAlarms(lc.stub, { until: clock() + 31 * 60_000 });
    expect((await socket?.next('activity.updated'))?.data).toMatchObject({ phase: 'closed', ended_reason: 'time_up', handed_in: true });
    socket?.ws.close();
    const live = (await get(`/courses/${lc.cid}/live`, s)).activities as Json[];
    expect(live.find((x) => x.activity_id === q.id)).toMatchObject({ phase: 'closed', handed_in: true, mine: [], items: [] });
  });
});

describe('score_on_submit', () => {
  it('answers with what is marked so far, follows the marking, and gives way to the published score', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await create(lc, { score_on_submit: true });
    await playQuestion(lc, q);
    await get(`/activities/${q.id}`, s);
    expect(await get(`/activities/${q.id}/my-response`, s)).not.toHaveProperty('early_score');
    const first = { score: 2, max: 5, pending_items: 1 };
    expect((await handIn(q, s, answers(q, 'OPTION-RIGHT'))).early_score).toEqual(first);
    const mine = await get(`/activities/${q.id}/my-response`, s);
    expect(mine.early_score).toEqual(first);
    for (const r of mine.results as Json[]) {
      expect(r).not.toHaveProperty('is_correct');
      expect(r).not.toHaveProperty('score');
    }
    await settle(lc, q);
    expect((await get(`/activities/${q.id}/my-response`, s)).early_score).toEqual(first);
    await gradeText(lc, q, s, 1);
    expect((await get(`/activities/${q.id}/my-response`, s)).early_score).toEqual({ score: 3, max: 5, pending_items: 0 });
    // Not a published result anywhere else.
    const row = ((await get(`/courses/${lc.cid}/activities`, s)).results as Json[]).find((x) => x.id === q.id);
    expect(JSON.stringify(row)).not.toMatch(/total_score|early_score":\{/);
    expect((await get(`/activities/${q.id}`, s)).my_submission).not.toHaveProperty('total_score');
    await publish(lc, q);
    const after = await get(`/activities/${q.id}/my-response`, s);
    expect(after).not.toHaveProperty('early_score');
    expect(after.submission).toMatchObject({ total_score: 3 });
  });

  it('goes with review score, counts an automatic hand-in, and is absent when off', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await create(lc, { score_on_submit: true, review: 'score', timing: 'personal' });
    await playQuestion(lc, q);
    await get(`/activities/${q.id}`, s);
    const body = { seq: 1, answers: answers(q, 'OPTION-RIGHT') };
    await json(await call('PUT', `/activities/${q.id}/draft`, { body, headers: await bearer(s) }));
    await drainAlarms(lc.stub, { until: clock() + 31 * 60_000 });
    // Not while the student's other device may still complete the collected paper.
    advance(POLICY.EXAM_DRAFT_REPLACE_MS);
    expect(await get(`/activities/${q.id}/my-response`, s)).toMatchObject({
      review: 'score',
      results: [],
      early_score: { score: 2, max: 5, pending_items: 1 },
    });
    const off = await create(lc, {});
    lc.staffHeaders = await bearer(lc.teacher);
    await playQuestion(lc, off);
    expect(await handIn(off, s, answers(off))).not.toHaveProperty('early_score');
    expect(await get(`/activities/${off.id}/my-response`, s)).not.toHaveProperty('early_score');
  });
});

describe('the settings', () => {
  it('missing keys keep what is stored, and are frozen once played; an older exam reads as class, full, off', async () => {
    const lc = await liveCourse(1);
    const q = await create(lc, { review: 'paper', timing: 'personal', score_on_submit: true });
    const read = async (id: string) => json(await staff(lc, 'GET', `/activities/${id}`));
    const now = await read(q.id);
    const put = async (body: Json) => staff(lc, 'PUT', `/activities/${q.id}`, body);
    expect(await json(await put({ rev: now.rev, title: 'New', exam: { shuffle_items: true } }))).toMatchObject({
      exam: { review: 'paper', timing: 'personal', score_on_submit: true, shuffle_items: true },
    });
    expect((await put({ rev: (await read(q.id)).rev, exam: { review: 'none' } })).status).toBe(400);
    expect(await json(await staff(lc, 'POST', `/activities/${q.id}/duplicate`), 201)).toMatchObject({
      exam: { review: 'paper', timing: 'personal', score_on_submit: true },
      allow_revise: false,
    });
    await playQuestion(lc, q);
    await settle(lc, q);
    const frozen = await put({ rev: (await read(q.id)).rev, exam: { review: 'full' } });
    expect(frozen.status).toBeGreaterThanOrEqual(400);
    expect((await read(q.id)).exam).toMatchObject({ review: 'paper' });
    const old = await create(lc, {});
    await d1
      .prepare(`UPDATE activities SET settings_json = '{"multi_scoring":"per_option"}', allow_revise = 1 WHERE id = ?`)
      .bind(old.id)
      .run();
    expect(await read(old.id)).toMatchObject({
      allow_revise: false,
      exam: { review: 'full', timing: 'class', score_on_submit: false, latest_end_at: null, multi_scoring: 'per_option' },
    });
  });

  it('a hand-in is final although a stored exam says otherwise', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await create(lc, {});
    await d1.prepare(`UPDATE activities SET allow_revise = 1 WHERE id = ?`).bind(q.id).run();
    await playQuestion(lc, q, { allow_revise: true });
    expect(await handIn(q, s, answers(q))).toMatchObject({ revise_allowed: false });
    const again = await call('POST', `/activities/${q.id}/submission`, {
      body: { answers: [] },
      headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(await errCode(again)).toBe('live.errAlreadyAnswered');
  });
});
