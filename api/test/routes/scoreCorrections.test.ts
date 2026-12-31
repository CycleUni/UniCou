import { d1 } from '../pg';
/**
 * Retroactive corrections of a closed exam (P1-24 minimal version, SDD §22.58): preview writes nothing; apply is one
 * batch, once per Idempotency-Key, with a record of every paper's score before and after; hand grades stay unless
 * named; a frozen roster needs an explicit yes; a student sees only their own, only once revealed.
 */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { mergeData } from '../../src/services/accounts/linking';
import { processExport } from '../../src/services/exports/exports';
import { call, errCode, fakeQueue, pushItems, testEnv } from '../helpers/app';
import { addMember, bearer, createUser, type TestUser } from '../helpers/fixtures';
import { drainAlarms, liveCourse, playQuestion, uploadFile, type LiveCourse, type Question } from '../helpers/live';
import { blocked, transaction } from '../helpers/locks';

interface Item {
  id: string;
  type: string;
  prompt: string;
  points: number;
  draw_group?: string | null;
  correct_text?: string | null;
  options: { id: string; label: string; is_correct?: boolean }[];
}
interface Exam {
  id: string;
  rev: number;
  items: Item[];
}
interface Preview {
  digest: string;
  no_change: boolean;
  roster_frozen: boolean;
  revealed: boolean;
  counts: Record<string, number>;
  students: {
    user_id: string;
    item_before: number | null;
    item_after: number | null;
    total_before: number;
    total_after: number;
    manual?: { response_id: string; score: number; corrected: number; replace: boolean };
  }[];
}
interface Correction {
  id: string;
  item_no: number;
  op: string;
  actor_id: string;
  reason: string;
  roster_frozen: boolean;
  key_before: Record<string, unknown>;
  key_after: Record<string, unknown>;
  changes: {
    user_id: string;
    item_before: number | null;
    item_after: number | null;
    total_before: number;
    total_after: number;
    replaced_manual: number | null;
  }[];
}
interface Applied {
  correction: Correction;
  replayed: boolean;
}

const SINGLE = {
  type: 'single',
  prompt: 'Pick one',
  points: 4,
  options: [{ label: 'A', is_correct: true }, { label: 'B' }, { label: 'C' }],
};
const MULTI = {
  type: 'multi',
  prompt: 'Pick all',
  points: 6,
  options: [{ label: 'X', is_correct: true }, { label: 'Y', is_correct: true }, { label: 'Z' }],
};
const TEXT = { type: 'text', prompt: 'Capital?', points: 2, correct_text: 'Taipei' };
const ESSAY = { type: 'text', prompt: 'Why?', points: 10 };
const FCM = '{"client_email":"x","private_key":"y"}';

async function createExam(lc: LiveCourse, items: unknown[], over: Record<string, unknown> = {}): Promise<Exam> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Midterm', items, ...over },
    headers: lc.staffHeaders,
  });
  if (res.status !== 201) throw new Error(`createExam ${res.status} ${await res.text()}`);
  return res.json();
}

const item = (q: Exam, i: number) => q.items[i]?.id ?? '';
const opts = (q: Exam, i: number, ...labels: string[]) => labels.map((l) => q.items[i]?.options.find((o) => o.label === l)?.id ?? '');
const choose = (q: Exam, i: number, ...labels: string[]) => ({ item_id: item(q, i), answer: { options: opts(q, i, ...labels) } });
const write = (q: Exam, i: number, text: string) => ({ item_id: item(q, i), answer: { text } });

async function handIn(s: TestUser, q: Exam, answers: unknown[]) {
  const res = await call('POST', `/activities/${q.id}/submission`, {
    body: { answers },
    headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
  });
  if (res.status !== 200) throw new Error(`handIn ${res.status} ${await res.text()}`);
}

async function settle(lc: LiveCourse, q: { id: string }) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders, body: { force: true } })).status).toBe(200);
  await drainAlarms(lc.stub);
}

/** Opens, lets each student hand in their answers (undefined = never hands in), closes. */
async function sit(lc: LiveCourse, q: Exam, papers: (unknown[] | undefined)[]) {
  await playQuestion(lc, q as unknown as Question);
  for (const [i, answers] of papers.entries()) if (answers !== undefined) await handIn(lc.students[i] as TestUser, q, answers);
  await settle(lc, q);
}

const preview = (lc: LiveCourse, q: Exam, i: number, change: unknown, override: string[] = [], headers = lc.staffHeaders) =>
  call('POST', `/activities/${q.id}/items/${item(q, i)}/corrections:preview`, { body: { change, override_manual: override }, headers });

const send = (
  lc: LiveCourse,
  q: Exam,
  i: number,
  body: Record<string, unknown>,
  key = crypto.randomUUID(),
  env_?: ReturnType<typeof testEnv>,
) =>
  call('POST', `/activities/${q.id}/items/${item(q, i)}/corrections`, {
    body,
    headers: { ...lc.staffHeaders, 'Idempotency-Key': key },
    ...(env_ ? { env: env_ } : {}),
  });

/** Preview, then apply what was previewed. */
async function correct(lc: LiveCourse, q: Exam, i: number, change: unknown, over: Record<string, unknown> = {}) {
  const override = (over.override_manual as string[] | undefined) ?? [];
  const p = await preview(lc, q, i, change, override);
  if (p.status !== 200) throw new Error(`preview ${p.status} ${await p.text()}`);
  const { digest } = await p.json<Preview>();
  const res = await send(lc, q, i, { change, reason: 'answer key was wrong', digest, ...over });
  if (res.status !== 200) throw new Error(`apply ${res.status} ${await res.text()}`);
  return (await res.json<Applied>()).correction;
}

const totals = async (q: { id: string }) => {
  const { results } = await d1
    .prepare(`SELECT user_id, total_score, auto_score, manual_score, status FROM submissions WHERE activity_id = ? ORDER BY user_id`)
    .bind(q.id)
    .all<{ user_id: string; total_score: number; auto_score: number; manual_score: number | null; status: string }>();
  return new Map(results.map((r) => [r.user_id, r]));
};
const totalOf = async (q: Exam, s: TestUser) => (await totals(q)).get(s.id)?.total_score;
const responseOf = (q: Exam, s: TestUser, i: number) =>
  d1
    .prepare(`SELECT id, score, is_correct, graded_by, graded_at, grade_rev, rev FROM responses WHERE user_id = ? AND item_id = ?`)
    .bind(s.id, item(q, i))
    .first<{ id: string; score: number | null; is_correct: number | null; graded_by: string | null; grade_rev: number; rev: number }>();

async function grade(lc: LiveCourse, q: Exam, s: TestUser, i: number, score: number | null) {
  const r = await responseOf(q, s, i);
  const res = await call('PATCH', `/responses/${r?.id}/grade`, { body: { score, rev: r?.grade_rev }, headers: lc.staffHeaders });
  expect(res.status).toBe(200);
}

/** Everything a correction could touch. */
async function snapshot() {
  const tables = [
    'activities',
    'activity_items',
    'item_options',
    'submissions',
    'responses',
    'courses',
    'audit_events',
    'score_corrections',
    'score_correction_changes',
  ];
  const out: Record<string, unknown> = {};
  for (const t of tables) out[t] = (await d1.prepare(`SELECT * FROM ${t} ORDER BY ctid`).all()).results;
  return out;
}

describe('preview', () => {
  it('shows who changes and by how much, and writes nothing', async () => {
    const lc = await liveCourse(3);
    const [a, b, c] = lc.students as [TestUser, TestUser, TestUser];
    const q = await createExam(lc, [SINGLE, TEXT]);
    await sit(lc, q, [[choose(q, 0, 'A'), write(q, 1, 'Taipei')], [choose(q, 0, 'B'), write(q, 1, 'Tainan')], [write(q, 1, 'x')]]);
    const before = await snapshot();
    const res = await preview(lc, q, 0, { op: 'set_key', option_ids: opts(q, 0, 'B') });
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    const p = await res.json<Preview>();
    expect(p.counts).toMatchObject({ papers: 3, answered: 2, blank: 1, changed: 2, up: 1, down: 1, manual_kept: 0 });
    expect(Object.fromEntries(p.students.map((s) => [s.user_id, [s.total_before, s.total_after]]))).toEqual({
      [a.id]: [6, 2],
      [b.id]: [0, 4],
    });
    expect(p.students.map((s) => s.user_id)).not.toContain(c.id);
    expect(await snapshot()).toEqual(before);
  });

  it('is refused unless the exam is closed, and for keys that do not fit the question', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc, [SINGLE, MULTI, ESSAY]);
    const change = { op: 'set_key', option_ids: opts(q, 0, 'B') };
    expect(await errCode(await preview(lc, q, 0, change))).toBe('live.errNotClosed');
    await playQuestion(lc, q as unknown as Question);
    expect(await errCode(await preview(lc, q, 0, change))).toBe('exam.errKeyWhileOpen');
    await settle(lc, q);
    // One key for single choice unless another answer is being accepted.
    expect((await preview(lc, q, 0, { op: 'set_key', option_ids: opts(q, 0, 'A', 'B') })).status).toBe(400);
    expect((await preview(lc, q, 0, { op: 'set_key', option_ids: opts(q, 1, 'X') })).status).toBe(400);
    expect((await preview(lc, q, 0, { op: 'set_key', correct_text: 'a' })).status).toBe(400);
    expect(await errCode(await preview(lc, q, 1, { op: 'add_accepted', option_ids: opts(q, 1, 'Z') }))).toBe(
      'exam.errCorrectionUnsupported',
    );
    // An essay graded by hand has no key to add to.
    expect(await errCode(await preview(lc, q, 2, { op: 'add_accepted', correct_text: 'because' }))).toBe('exam.errCorrectionUnsupported');
  });
});

describe('apply', () => {
  it('rescores, records who and why with every before / after, and a resend changes nothing', async () => {
    const lc = await liveCourse(3);
    const [a, b, c] = lc.students as [TestUser, TestUser, TestUser];
    const q = await createExam(lc, [SINGLE, TEXT]);
    await sit(lc, q, [[choose(q, 0, 'A'), write(q, 1, 'Taipei')], [choose(q, 0, 'B'), write(q, 1, 'Tainan')], [write(q, 1, 'x')]]);
    const rev = (await responseOf(q, a, 0))?.rev;
    const change = { op: 'set_key', option_ids: opts(q, 0, 'B') };
    const { digest } = await (await preview(lc, q, 0, change)).json<Preview>();
    const key = crypto.randomUUID();
    const body = { change, reason: 'B is right', digest };
    const first = await send(lc, q, 0, body, key);
    expect(first.status).toBe(200);
    const { correction, replayed } = await first.json<Applied>();
    expect(replayed).toBe(false);
    expect(correction).toMatchObject({
      item_no: 1,
      op: 'set_key',
      actor_id: lc.teacher.id,
      reason: 'B is right',
      key_before: { option_ids: opts(q, 0, 'A'), full_credit: false },
      key_after: { option_ids: opts(q, 0, 'B'), full_credit: false },
    });
    expect(
      Object.fromEntries(correction.changes.map((x) => [x.user_id, [x.item_before, x.item_after, x.total_before, x.total_after]])),
    ).toEqual({ [a.id]: [4, 0, 6, 2], [b.id]: [0, 4, 0, 4] });
    expect([await totalOf(q, a), await totalOf(q, b), await totalOf(q, c)]).toEqual([2, 4, 0]);
    expect(await responseOf(q, a, 0)).toMatchObject({ score: 0, is_correct: 0, rev });
    expect(await responseOf(q, b, 0)).toMatchObject({ score: 4, is_correct: 1 });
    const view = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<Exam>();
    expect(view.items[0]?.options.map((o) => o.is_correct)).toEqual([false, true, false]);

    const after = await snapshot();
    const again = await send(lc, q, 0, body, key);
    expect(again.status).toBe(200);
    expect(again.headers.get('Idempotent-Replayed')).toBe('true');
    expect((await again.json<Applied>()).correction.id).toBe(correction.id);
    expect(await snapshot()).toEqual(after);
    // The same key for something else, and an old preview under a new key.
    expect(await errCode(await send(lc, q, 0, { ...body, reason: 'other' }, key))).toBe('common.errIdempotencyMismatch');
    expect(await errCode(await send(lc, q, 0, body))).toBe('exam.errCorrectionStale');
    const same = await (await preview(lc, q, 0, change)).json<Preview>();
    expect(same.no_change).toBe(true);
    expect(await errCode(await send(lc, q, 0, { ...body, digest: same.digest }))).toBe('exam.errCorrectionNoChange');
    expect(await snapshot()).toEqual(after);
    const audits = await d1.prepare(`SELECT actor_id FROM audit_events WHERE action = 'exam.score_correction'`).all();
    expect(audits.results).toEqual([{ actor_id: lc.teacher.id }]);
  });

  it('two sends at once apply once', async () => {
    const lc = await liveCourse(2);
    const [a] = lc.students as [TestUser];
    const q = await createExam(lc, [SINGLE]);
    await sit(lc, q, [[choose(q, 0, 'B')], [choose(q, 0, 'A')]]);
    const change = { op: 'add_accepted', option_ids: opts(q, 0, 'B') };
    const { digest } = await (await preview(lc, q, 0, change)).json<Preview>();
    const key = crypto.randomUUID();
    const results = await Promise.all([1, 2].map(() => send(lc, q, 0, { change, reason: 'both', digest }, key)));
    expect(results.map((r) => r.status)).toEqual([200, 200]);
    const rows = await d1.prepare(`SELECT COUNT(*) AS n FROM score_corrections WHERE activity_id = ?`).bind(q.id).first();
    expect(rows).toEqual({ n: 1 });
    expect(await totalOf(q, a)).toBe(4);
  });

  it('refuses a preview that a grade has overtaken', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [TestUser];
    const q = await createExam(lc, [SINGLE, ESSAY]);
    await sit(lc, q, [[choose(q, 0, 'B'), write(q, 1, 'because')]]);
    const change = { op: 'full_credit' };
    const { digest } = await (await preview(lc, q, 0, change)).json<Preview>();
    await grade(lc, q, a, 1, 7);
    expect(await errCode(await send(lc, q, 0, { change, reason: 'x', digest }))).toBe('exam.errCorrectionStale');
    expect(await totalOf(q, a)).toBe(7);
    await correct(lc, q, 0, change);
    expect(await totalOf(q, a)).toBe(11);
  });
});

describe('a grade given at the same moment', () => {
  it('is waited for, and kept: the correction is out of date', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [TestUser];
    const q = await createExam(lc, [TEXT]);
    await sit(lc, q, [[write(q, 0, 'Tainan')]]);
    const change = { op: 'add_accepted', correct_text: 'Tainan' };
    const { digest } = await (await preview(lc, q, 0, change)).json<Preview>();
    const r = await responseOf(q, a, 0);
    // PATCH /responses/{rid}/grade, stopped before its COMMIT.
    const other = await transaction();
    await other.run(`UPDATE responses SET score = 1, graded_by = $1, graded_at = $2, grade_rev = grade_rev + 1 WHERE id = $3`, [
      lc.teacher.id,
      1_790_000_000_000,
      r?.id ?? '',
    ]);
    const sent = send(lc, q, 0, { change, reason: 'late', digest });
    await blocked();
    await other.commit();
    expect(await errCode(await sent)).toBe('exam.errCorrectionStale');
    expect(await responseOf(q, a, 0)).toMatchObject({ score: 1, graded_by: lc.teacher.id, grade_rev: (r?.grade_rev ?? 0) + 1 });
    const { n } =
      (await d1.prepare(`SELECT COUNT(*) AS n FROM score_corrections WHERE activity_id = ?`).bind(q.id).first<{ n: number }>()) ?? {};
    expect(n).toBe(0);
  });

  it('of the whole class and a correction never wait for each other', async () => {
    const lc = await liveCourse(2);
    const q = await createExam(lc, [SINGLE, ESSAY]);
    await sit(
      lc,
      q,
      lc.students.map(() => [choose(q, 0, 'B'), write(q, 1, 'because')]),
    );
    const change = { op: 'full_credit' };
    const { digest } = await (await preview(lc, q, 0, change)).json<Preview>();
    const { results } = await d1
      .prepare(`SELECT id, grade_rev FROM responses WHERE item_id = ? ORDER BY id`)
      .bind(item(q, 1))
      .all<{ id: string; grade_rev: number }>();
    const [first = { id: '' }, last = { id: '' }] = results;
    // Last answer first in the request and (rewritten until it lies behind) in the table: neither may be the order they are taken in.
    const behind = async () =>
      (await d1.prepare(`SELECT id FROM responses WHERE id IN (?, ?) ORDER BY ctid`).bind(first.id, last.id).first<string>('id')) ===
      last.id;
    for (let i = 0; i < 50 && !(await behind()); i++) await d1.prepare(`UPDATE responses SET rev = rev WHERE id = ?`).bind(first.id).run();
    expect(await behind()).toBe(true);
    const other = await transaction();
    await other.run(`SELECT 1 FROM responses WHERE id = $1 FOR UPDATE`, [first.id]);
    const grades = [...results].reverse().map((r) => ({ response_id: r.id, score: 5, rev: r.grade_rev }));
    const graded = call('POST', `/activities/${q.id}/grades:bulk`, { body: { item_id: item(q, 1), grades }, headers: lc.staffHeaders });
    await blocked();
    const free = await d1.prepare(`SELECT id FROM responses WHERE id = ? FOR UPDATE SKIP LOCKED`).bind(last.id).all();
    const sent = send(lc, q, 0, { change, reason: 'same time', digest });
    await other.commit();
    expect((await graded).status).toBe(200);
    expect([200, 409]).toContain((await sent).status);
    expect(free.results).toHaveLength(1);
  });

  it('a new text key, which takes the exam first, does not end in a deadlock either', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [TestUser];
    const q = await createExam(lc, [TEXT]);
    await sit(lc, q, [[write(q, 0, 'Tainan')]]);
    const change = { op: 'add_accepted', correct_text: 'Tainan' };
    const { digest } = await (await preview(lc, q, 0, change)).json<Preview>();
    const r = await responseOf(q, a, 0);
    // PUT …/text-key (answerKey.ts) between its first statement and the one on the answers.
    const other = await transaction();
    await other.run(`UPDATE activities SET rev = rev + 1 WHERE id = $1`, [q.id]);
    const sent = send(lc, q, 0, { change, reason: 'same time', digest });
    await blocked();
    await other.run(`UPDATE responses SET grade_rev = grade_rev + 1 WHERE id = $1`, [r?.id ?? '']);
    await other.commit();
    expect(await errCode(await sent)).toBe('exam.errCorrectionStale');
  });
});

describe('several graders at the same moment', () => {
  const ESSAYS = [
    { ...ESSAY, prompt: 'Why?' },
    { ...ESSAY, prompt: 'How?' },
    { ...ESSAY, prompt: 'When?' },
  ];
  /** The answers to one question, or the exam's papers, by id. */
  const answers = async (q: Exam, i: number) =>
    (
      await d1
        .prepare(`SELECT id, grade_rev FROM responses WHERE item_id = ? ORDER BY id`)
        .bind(item(q, i))
        .all<{ id: string; grade_rev: number }>()
    ).results;
  const papers = async (q: Exam) =>
    (await d1.prepare(`SELECT id FROM submissions WHERE activity_id = ? ORDER BY id`).bind(q.id).all<{ id: string }>()).results;
  /** Rewrites the first of two rows until it lies behind the second in the table, so that an order taken from the table is not the one by id. */
  async function lastFirst(table: 'responses' | 'submissions', rows: { id: string }[]) {
    const [first = { id: '' }, last = { id: '' }] = rows;
    const behind = async () =>
      (await d1.prepare(`SELECT id FROM ${table} WHERE id IN (?, ?) ORDER BY ctid`).bind(first.id, last.id).first<string>('id')) ===
      last.id;
    for (let i = 0; i < 50 && !(await behind()); i++) await d1.prepare(`UPDATE ${table} SET rev = rev WHERE id = ?`).bind(first.id).run();
    expect(await behind()).toBe(true);
    // With statistics Postgres reads so small a table as it lies; without them it may go through the primary key, and be in order by luck.
    await d1.exec(`ANALYZE ${table}`);
    return { first: first.id, last: last.id };
  }
  const bulk = async (lc: LiveCourse, q: Exam, i: number, score: number) => {
    const grades = (await answers(q, i)).map((r) => ({ response_id: r.id, score, rev: r.grade_rev }));
    return () => call('POST', `/activities/${q.id}/grades:bulk`, { body: { item_id: item(q, i), grades }, headers: lc.staffHeaders });
  };
  const single = async (lc: LiveCourse, q: Exam, s: TestUser, i: number, score: number | null) => {
    const r = await responseOf(q, s, i);
    return () => call('PATCH', `/responses/${r?.id}/grade`, { body: { score, rev: r?.grade_rev }, headers: lc.staffHeaders });
  };
  const newKey = async (lc: LiveCourse, q: Exam, i: number, key: string) => {
    const { rev } = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<Exam>();
    return () =>
      call('PUT', `/activities/${q.id}/items/${item(q, i)}/correct-text`, { body: { correct_text: key, rev }, headers: lc.staffHeaders });
  };
  /** Two papers that answer every question with "Tainan". */
  async function twoPapers(items: unknown[]) {
    const lc = await liveCourse(2);
    const q = await createExam(lc, items);
    await sit(
      lc,
      q,
      lc.students.map(() => items.map((_, i) => write(q, i, 'Tainan'))),
    );
    return { lc, q };
  }
  const scoresOf = async (q: Exam) => [...(await totals(q)).values()].map((s) => s.total_score);

  it('a bulk grade and a new key of the same question: neither fails, and the grades given by hand stay', async () => {
    const { lc, q } = await twoPapers([TEXT]);
    const { first } = await lastFirst('responses', await answers(q, 0));
    const [grading, keying] = [await bulk(lc, q, 0, 1), await newKey(lc, q, 0, 'Tainan')];
    const other = await transaction();
    await other.run(`SELECT 1 FROM responses WHERE id = $1 FOR UPDATE`, [first]);
    // The grades wait for the first answer; a key change that takes the last one meanwhile is what they would wait for next.
    const graded = grading();
    await blocked();
    const keyed = keying();
    await blocked(2);
    await other.commit();
    const [g, k] = [await graded, await keyed];
    expect([g.status, k.status]).toEqual([200, 200]);
    expect(await g.json()).toMatchObject({ updated: 2, conflicts: [] });
    expect(await k.json()).toMatchObject({ regraded: 0, kept_manual: 2 });
    expect(await scoresOf(q)).toEqual([1, 1]);
  });

  it('a new key takes the answers by id, and grades sent on top of it are out of date', async () => {
    const { lc, q } = await twoPapers([TEXT]);
    const { first, last } = await lastFirst('responses', await answers(q, 0));
    const [grading, keying] = [await bulk(lc, q, 0, 1), await newKey(lc, q, 0, 'Tainan')];
    const other = await transaction();
    await other.run(`SELECT 1 FROM responses WHERE id = $1 FOR UPDATE`, [first]);
    const keyed = keying();
    await blocked();
    const free = await d1.prepare(`SELECT id FROM responses WHERE id = ? FOR UPDATE SKIP LOCKED`).bind(last).all();
    const graded = grading();
    await blocked(2);
    await other.commit();
    const [g, k] = [await graded, await keyed];
    expect(free.results).toHaveLength(1);
    expect([g.status, k.status]).toEqual([200, 200]);
    expect(await k.json()).toMatchObject({ regraded: 2, kept_manual: 0 });
    expect(await g.json()).toMatchObject({ updated: 0, conflicts: [{ current_rev: 1 }, { current_rev: 1 }] });
    expect(await scoresOf(q)).toEqual([2, 2]);
  });

  it.each(['bulk grade', 'new key'])('a %s takes the papers by id too', async (what) => {
    const { lc, q } = await twoPapers([TEXT]);
    const { first, last } = await lastFirst('submissions', await papers(q));
    const send_ = what === 'new key' ? await newKey(lc, q, 0, 'Tainan') : await bulk(lc, q, 0, 2);
    // Someone grading another question of the same papers, between the two of them.
    const other = await transaction();
    await other.run(`SELECT 1 FROM submissions WHERE id = $1 FOR UPDATE`, [first]);
    const sent = send_();
    await blocked();
    const second = await other.run(`SELECT 1 FROM submissions WHERE id = $1 FOR UPDATE`, [last]).then(
      () => 'taken',
      (e: unknown) => (e as { code?: string }).code,
    );
    await other.commit();
    expect({ second, status: (await sent).status }).toEqual({ second: 'taken', status: 200 });
    expect(await scoresOf(q)).toEqual([2, 2]);
  });

  it('grades of three questions of the same papers all count in the totals', async () => {
    const { lc, q } = await twoPapers(ESSAYS);
    const [a, b] = lc.students as [TestUser, TestUser];
    const requests = [await bulk(lc, q, 0, 1), await bulk(lc, q, 1, 2), await single(lc, q, a, 2, 4)];
    // Each has written its scores and waits for the papers, with nothing of the others committed yet.
    const other = await transaction();
    await other.run(`SELECT 1 FROM submissions WHERE activity_id = $1 ORDER BY id FOR UPDATE`, [q.id]);
    const sent: ReturnType<typeof call>[] = [];
    for (const request of requests) {
      sent.push(request());
      await blocked(sent.length);
    }
    await other.commit();
    expect((await Promise.all(sent)).map((r) => r.status)).toEqual([200, 200, 200]);
    expect([await totalOf(q, a), await totalOf(q, b)]).toEqual([7, 3]);
    expect((await totals(q)).get(a.id)).toMatchObject({ manual_score: 7, status: 'graded' });
    expect((await totals(q)).get(b.id)).toMatchObject({ manual_score: 3, status: 'submitted' });
  });

  it.each(['the key', 'the grades'])('a new key and grades of another question both count, %s first', async (which) => {
    const { lc, q } = await twoPapers([TEXT, ESSAY]);
    const requests = [await newKey(lc, q, 0, 'Tainan'), await bulk(lc, q, 1, 5)];
    if (which === 'the grades') requests.reverse();
    const other = await transaction();
    await other.run(`SELECT 1 FROM submissions WHERE activity_id = $1 ORDER BY id FOR UPDATE`, [q.id]);
    const sent: ReturnType<typeof call>[] = [];
    for (const request of requests) {
      sent.push(request());
      await blocked(sent.length);
    }
    await other.commit();
    expect((await Promise.all(sent)).map((r) => r.status)).toEqual([200, 200]);
    expect([...(await totals(q)).values()]).toMatchObject([
      { auto_score: 2, manual_score: 5, total_score: 7 },
      { auto_score: 2, manual_score: 5, total_score: 7 },
    ]);
  });

  it('a bulk grade and the merge of a student of that class: neither fails, and the grade moves with the paper', async () => {
    const { lc, q } = await twoPapers([ESSAY]);
    const [first, last] = (await d1
      .prepare(`SELECT id, user_id FROM responses WHERE activity_id = ? ORDER BY id`)
      .bind(q.id)
      .all<{ id: string; user_id: string }>()
      .then((r) => r.results)) as [{ user_id: string }, { id: string }];
    const survivor = await createUser();
    const grading = await bulk(lc, q, 0, 5);
    const other = await transaction();
    await other.run(`SELECT 1 FROM responses WHERE id = $1 FOR UPDATE`, [last.id]);
    // The grades hold the student's answer and wait for the other one; the merge comes to wait for the student's answer.
    const graded = grading();
    await blocked();
    const merged = mergeData(env, survivor.id, first.user_id, {}).then(
      () => 'merged',
      (e: unknown) => (e as { code?: string }).code,
    );
    await blocked(2);
    await other.commit();
    expect([(await graded).status, await merged]).toEqual([200, 'merged']);
    expect(await responseOf(q, survivor, 0)).toMatchObject({ score: 5 });
    expect(await totalOf(q, survivor)).toBe(5);
  });

  it('a new key waits for a hand grade being cleared, and scores that answer as well', async () => {
    const { lc, q } = await twoPapers([TEXT]);
    const [a, b] = lc.students as [TestUser, TestUser];
    await grade(lc, q, a, 0, 1);
    const [clearing, keying] = [await single(lc, q, a, 0, null), await newKey(lc, q, 0, 'Tainan')];
    const other = await transaction();
    await other.run(`SELECT 1 FROM submissions WHERE activity_id = $1 ORDER BY id FOR UPDATE`, [q.id]);
    const cleared = clearing();
    await blocked();
    const keyed = keying();
    await blocked(2);
    await other.commit();
    expect([(await cleared).status, (await keyed).status]).toEqual([200, 200]);
    expect([await totalOf(q, a), await totalOf(q, b)]).toEqual([2, 2]);
    expect(await responseOf(q, a, 0)).toMatchObject({ score: 2, is_correct: 1, graded_at: null });
  });

  it.each(['new key', 'correction'])('a hand grade cleared during a %s is refused, and then cleared by the new key', async (what) => {
    const { lc, q } = await twoPapers([TEXT]);
    const [a] = lc.students as [TestUser];
    await grade(lc, q, a, 0, 1);
    let change = await newKey(lc, q, 0, 'Tainan');
    if (what === 'correction') {
      const add = { op: 'add_accepted', correct_text: 'Tainan' };
      const { digest } = await (await preview(lc, q, 0, add)).json<Preview>();
      change = () => send(lc, q, 0, { change: add, reason: 'both are right', digest });
    }
    const other = await transaction();
    await other.run(`SELECT 1 FROM submissions WHERE activity_id = $1 ORDER BY id FOR UPDATE`, [q.id]);
    const changed = change();
    await blocked();
    // Reads the old key: the new one is written but not committed.
    const clearing = await single(lc, q, a, 0, null);
    const cleared = clearing();
    await blocked(2);
    await other.commit();
    expect((await changed).status).toBe(200);
    expect(await errCode(await cleared)).toBe('common.errConflict');
    expect(await responseOf(q, a, 0)).toMatchObject({ score: 1, graded_by: lc.teacher.id });
    expect((await (await single(lc, q, a, 0, null))()).status).toBe(200);
    expect(await responseOf(q, a, 0)).toMatchObject({ score: 2, is_correct: 1, graded_at: null });
  });
});

describe('another accepted answer', () => {
  it('single choice takes either option, also after the exam is opened again', async () => {
    const lc = await liveCourse(3);
    const [a, b, c] = lc.students as [TestUser, TestUser, TestUser];
    const q = await createExam(lc, [SINGLE]);
    await sit(lc, q, [[choose(q, 0, 'A')], [choose(q, 0, 'B')]]);
    const done = await correct(lc, q, 0, { op: 'add_accepted', option_ids: opts(q, 0, 'B') });
    expect(done.changes.map((x) => [x.user_id, x.total_after])).toEqual([[b.id, 4]]);
    expect(await totalOf(q, a)).toBe(4);
    // Opened again (the same run): the late student's answer is scored with both keys.
    await playQuestion(lc, q as unknown as Question);
    await handIn(c, q, [choose(q, 0, 'B')]);
    await settle(lc, q);
    expect([await totalOf(q, a), await totalOf(q, b), await totalOf(q, c)]).toEqual([4, 4, 4]);
    expect(await responseOf(q, c, 0)).toMatchObject({ is_correct: 1, score: 4 });
  });

  it('the exam can be duplicated with both keys, and the copy played; one typed with two is refused', async () => {
    const lc = await liveCourse(2);
    const q = await createExam(lc, [SINGLE]);
    await sit(lc, q, [[choose(q, 0, 'A')], [choose(q, 0, 'B')]]);
    await correct(lc, q, 0, { op: 'add_accepted', option_ids: opts(q, 0, 'B') });
    const res = await call('POST', `/activities/${q.id}/duplicate`, { headers: lc.staffHeaders });
    expect(res.status).toBe(201);
    const copy = await res.json<Question>();
    expect(copy.status).toBe('ready');
    expect(copy.items[0]?.options.filter((o) => o.is_correct).map((o) => o.label)).toEqual(['A', 'B']);
    await playQuestion(lc, copy);

    const typed = await call('POST', `/courses/${lc.cid}/activities`, {
      body: {
        kind: 'exam',
        title: 'E',
        status: 'ready',
        items: [{ ...SINGLE, options: SINGLE.options.map((o) => ({ ...o, is_correct: true })) }],
      },
      headers: lc.staffHeaders,
    });
    expect(typed.status).toBe(400);
    expect(JSON.stringify(await typed.json())).toContain('activities.validation.singleOneCorrect');
  });

  it('text answers are added to the key', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [TestUser, TestUser];
    const q = await createExam(lc, [TEXT]);
    await sit(lc, q, [[write(q, 0, 'Taipei')], [write(q, 0, '台北')]]);
    const done = await correct(lc, q, 0, { op: 'add_accepted', correct_text: '台北' });
    expect(done.key_after).toEqual({ correct_text: 'Taipei\n台北', full_credit: false });
    expect([await totalOf(q, a), await totalOf(q, b)]).toEqual([2, 2]);
  });
});

describe('hand grades', () => {
  it('stay unless the teacher names the answer', async () => {
    const lc = await liveCourse(3);
    const [a, b, c] = lc.students as [TestUser, TestUser, TestUser];
    const q = await createExam(lc, [TEXT]);
    await sit(lc, q, [[write(q, 0, '台北')], [write(q, 0, 'Taibei')], [write(q, 0, 'Kaohsiung')]]);
    await grade(lc, q, a, 0, 1);
    await grade(lc, q, b, 0, 1.5);
    const change = { op: 'set_key', correct_text: 'Taipei\n台北\nTaibei' };
    const p = await (await preview(lc, q, 0, change)).json<Preview>();
    expect(p.counts).toMatchObject({ manual_kept: 2, manual_replaced: 0, changed: 0 });
    expect(p.students.map((s) => [s.user_id, s.manual?.score, s.manual?.corrected])).toEqual(
      expect.arrayContaining([
        [a.id, 1, 2],
        [b.id, 1.5, 2],
      ]),
    );
    const aResponse = p.students.find((s) => s.user_id === a.id)?.manual?.response_id ?? '';
    const done = await correct(lc, q, 0, change, { override_manual: [aResponse] });
    expect(done.changes.map((x) => [x.user_id, x.item_before, x.item_after, x.replaced_manual])).toEqual([[a.id, 1, 2, 1]]);
    expect(await responseOf(q, a, 0)).toMatchObject({ score: 2, graded_by: null, is_correct: 1 });
    expect(await responseOf(q, b, 0)).toMatchObject({ score: 1.5, graded_by: lc.teacher.id });
    expect([await totalOf(q, a), await totalOf(q, b), await totalOf(q, c)]).toEqual([2, 1.5, 0]);
    // Only a hand-graded answer the preview listed can be replaced.
    const cResponse = (await responseOf(q, c, 0))?.id ?? '';
    const next = await (await preview(lc, q, 0, { op: 'full_credit' }, [cResponse])).json<Preview>();
    expect(
      (await send(lc, q, 0, { change: { op: 'full_credit' }, reason: 'x', digest: next.digest, override_manual: [cResponse] })).status,
    ).toBe(400);
  });
});

describe('full credit', () => {
  it('gives every handed-in paper the points, blank ones too, and keeps doing so', async () => {
    const lc = await liveCourse(4);
    const [a, b, c, d] = lc.students as [TestUser, TestUser, TestUser, TestUser];
    const q = await createExam(lc, [SINGLE, ESSAY]);
    // d never hands in.
    await sit(lc, q, [[choose(q, 0, 'A'), write(q, 1, 'long')], [choose(q, 0, 'B')], [write(q, 1, 'only the essay')]]);
    await grade(lc, q, a, 1, 8);
    await grade(lc, q, c, 1, 5);
    const done = await correct(lc, q, 0, { op: 'full_credit' });
    expect(Object.fromEntries(done.changes.map((x) => [x.user_id, [x.total_before, x.total_after]]))).toEqual({
      [b.id]: [0, 4],
      [c.id]: [5, 9],
    });
    expect([await totalOf(q, a), await totalOf(q, b), await totalOf(q, c), await totalOf(q, d)]).toEqual([12, 4, 9, undefined]);
    // Right and wrong stay what they were.
    expect(await responseOf(q, b, 0)).toMatchObject({ score: 4, is_correct: 0 });
    // A later grade of another item recomputes the total with the credit still in it.
    await grade(lc, q, c, 1, 6);
    expect(await totalOf(q, c)).toBe(10);
    // The score export's item column agrees with the total for the blank paper.
    const job = await (
      await call('POST', `/courses/${lc.cid}/exports`, {
        body: { kind: 'exam_scores', params: { activity_id: q.id } },
        headers: lc.staffHeaders,
        env: testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue }),
      })
    ).json<{ id: string }>();
    expect(await processExport(env, job.id, 1)).toBe('done');
    const stored = await d1.prepare(`SELECT r2_key FROM export_jobs WHERE id = ?`).bind(job.id).first<{ r2_key: string }>();
    const csv = (await (await env.UNICOU_R2_EXPORTS.get(stored?.r2_key ?? ''))?.text()) ?? '';
    // Auto-graded, hand-graded, total, question 1, question 2 — the blank paper (c) has the 4 points in its first-item column.
    expect(csv).toContain(',4,6,10,4,6');
    // Opened again: whatever d answers earns the points.
    await playQuestion(lc, q as unknown as Question);
    await handIn(d, q, [choose(q, 0, 'C')]);
    await settle(lc, q);
    expect([await totalOf(q, b), await totalOf(q, c), await totalOf(q, d)]).toEqual([4, 10, 4]);
    // Giving the key again takes the credit back.
    await correct(lc, q, 0, { op: 'set_key', option_ids: opts(q, 0, 'A') });
    expect([await totalOf(q, a), await totalOf(q, b), await totalOf(q, c), await totalOf(q, d)]).toEqual([12, 0, 6, 0]);
  });

  it('on a drawn item only reaches the students who drew it', async () => {
    const lc = await liveCourse(4);
    const pool = (prompt: string) => ({ ...SINGLE, prompt, draw_group: 'p' });
    const q = await createExam(lc, [pool('p1'), pool('p2')], { exam: { draw_groups: [{ key: 'p', pick: 1 }] } });
    await playQuestion(lc, q as unknown as Question);
    const drew = new Map<string, string>();
    for (const s of lc.students) {
      const paper = await (await call('GET', `/activities/${q.id}`, { headers: await bearer(s) })).json<Exam>();
      drew.set(s.id, paper.items[0]?.id ?? '');
      await handIn(s, q, []);
    }
    await settle(lc, q);
    const done = await correct(lc, q, 0, { op: 'full_credit' });
    const expected = lc.students.filter((s) => drew.get(s.id) === item(q, 0)).map((s) => s.id);
    expect(done.changes.map((x) => x.user_id).sort()).toEqual(expected.sort());
    for (const s of lc.students) expect(await totalOf(q, s)).toBe(drew.get(s.id) === item(q, 0) ? 4 : 0);
  });
});

describe('hotspot and numeric keys', () => {
  it('a region can be added or the regions replaced', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [TestUser, TestUser];
    const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1]);
    const media = await uploadFile(lc, lc.teacher, 'item_media', png, 'image/png', 'map.png');
    const q = await createExam(lc, [
      {
        type: 'hotspot',
        prompt: 'Where?',
        points: 5,
        media_file_id: media,
        hotspot: { aspect: 1, tolerance: 0, regions: [{ shape: 'circle', x: 0.2, y: 0.2, r: 0.1 }] },
      },
    ]);
    const tap = (x: number, y: number) => [{ item_id: item(q, 0), answer: { point: { x, y } } }];
    await sit(lc, q, [tap(0.2, 0.2), tap(0.8, 0.8)]);
    await correct(lc, q, 0, { op: 'add_accepted', hotspot: { regions: [{ shape: 'circle', x: 0.8, y: 0.8, r: 0.1 }] } });
    expect([await totalOf(q, a), await totalOf(q, b)]).toEqual([5, 5]);
    await correct(lc, q, 0, { op: 'set_key', hotspot: { regions: [{ shape: 'rect', x: 0.7, y: 0.7, w: 0.2, h: 0.2 }] } });
    expect([await totalOf(q, a), await totalOf(q, b)]).toEqual([0, 5]);
  });

  it('a formula can be fixed; each answer is judged with the values its student had', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [TestUser, TestUser];
    const variables = [{ name: 'm', min: 2, max: 900, step: 1, decimals: 0 }];
    const q = await createExam(lc, [
      {
        type: 'numeric',
        prompt: 'Twice {{m}}?',
        points: 3,
        numeric: { variables, formula: 'm * 3', tolerance: { mode: 'abs', value: 0 } },
      },
    ]);
    await playQuestion(lc, q as unknown as Question);
    const mine = async (s: TestUser) => {
      const res = await call('GET', `/activities/${q.id}`, {
        headers: await bearer(s),
      });
      return Number(/Twice (\d+)/.exec((await res.json<Exam>()).items[0]?.prompt ?? '')?.[1]);
    };
    await handIn(a, q, [{ item_id: item(q, 0), answer: { number: (await mine(a)) * 2 } }]);
    await handIn(b, q, [{ item_id: item(q, 0), answer: { number: (await mine(b)) * 3 } }]);
    await settle(lc, q);
    const tolerance = { mode: 'abs', value: 0 };
    expect((await preview(lc, q, 0, { op: 'set_key', numeric: { formula: 'z * 2', tolerance } })).status).toBe(400);
    expect(await errCode(await preview(lc, q, 0, { op: 'add_accepted', numeric: { formula: 'm * 2', tolerance } }))).toBe(
      'exam.errCorrectionUnsupported',
    );
    await correct(lc, q, 0, { op: 'set_key', numeric: { formula: 'm * 2', tolerance } });
    expect([await totalOf(q, a), await totalOf(q, b)]).toEqual([3, 0]);
  });
});

describe('a frozen roster', () => {
  it('needs an explicit yes, and the record says so', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [TestUser];
    const q = await createExam(lc, [SINGLE]);
    await sit(lc, q, [[choose(q, 0, 'B')]]);
    const change = { op: 'full_credit' };
    const early = await (await preview(lc, q, 0, change)).json<Preview>();
    expect((await call('POST', `/courses/${lc.cid}/roster-freeze`, { headers: lc.staffHeaders })).status).toBe(200);
    // Frozen since the preview.
    expect(await errCode(await send(lc, q, 0, { change, reason: 'x', digest: early.digest }))).toBe('exam.errCorrectionStale');
    const p = await (await preview(lc, q, 0, change)).json<Preview>();
    expect(p.roster_frozen).toBe(true);
    expect(await errCode(await send(lc, q, 0, { change, reason: 'x', digest: p.digest }))).toBe('exam.errCorrectionRosterFrozen');
    expect(await totalOf(q, a)).toBe(0);
    const done = await correct(lc, q, 0, change, { acknowledge_frozen: true });
    expect(done.roster_frozen).toBe(true);
    expect(await totalOf(q, a)).toBe(4);
  });
});

describe('who sees it', () => {
  it('students cannot correct; each sees only their own change, and only once revealed', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [TestUser, TestUser];
    const q = await createExam(lc, [SINGLE]);
    await sit(lc, q, [[choose(q, 0, 'B')], [choose(q, 0, 'C')]]);
    const change = { op: 'set_key', option_ids: opts(q, 0, 'B') };
    expect((await preview(lc, q, 0, change, [], await bearer(a))).status).toBe(403);
    const denied = await call('POST', `/activities/${q.id}/items/${item(q, 0)}/corrections`, {
      body: { change, reason: 'x', digest: 'x' },
      headers: { ...(await bearer(a)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(denied.status).toBe(403);
    const outsider = await createUser();
    expect((await preview(lc, q, 0, change, [], await bearer(outsider))).status).toBe(404);
    await correct(lc, q, 0, change);
    const mine = async (s: TestUser) => (await call('GET', `/activities/${q.id}/corrections`, { headers: await bearer(s) })).json();
    expect(await mine(a)).toEqual({ results: [], questions: [], appeals_until: null });
    expect((await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders })).status).toBe(200);
    const seen = (await mine(a)) as { results: Record<string, unknown>[] };
    expect(seen.results).toEqual([
      {
        id: expect.any(String) as unknown,
        item_id: item(q, 0),
        item_no: 1,
        op: 'set_key',
        reason: 'answer key was wrong',
        created_at: expect.any(Number) as unknown,
        item_before: 0,
        item_after: 4,
        total_before: 0,
        total_after: 4,
      },
    ]);
    // b's score did not move: nothing to show.
    expect(await mine(b)).toEqual({
      results: [],
      questions: [{ item_id: item(q, 0), score: 0, by: 'key', changes: [], can_appeal: true, appeal: null }],
      appeals_until: expect.any(Number) as unknown,
    });
    // A TA reads and applies like the teacher.
    const ta = await createUser({ role: 'ta' });
    await addMember(lc.cid, ta, 'ta');
    const all = await (
      await call('GET', `/activities/${q.id}/corrections`, { headers: await bearer(ta) })
    ).json<{
      results: Correction[];
    }>();
    expect(all.results[0]?.changes.map((x) => x.user_id)).toEqual([a.id]);
    // It is in their own data export.
    const data = await (await call('POST', '/me/data-export', { headers: await bearer(a) })).json<{ score_corrections?: unknown[] }>();
    expect(data.score_corrections).toHaveLength(1);
  });

  it('tells only the students whose score changed, if they want it and can see the score', async () => {
    const lc = await liveCourse(3);
    const [a, b, c] = lc.students as [TestUser, TestUser, TestUser];
    const q = await createExam(lc, [SINGLE]);
    await sit(lc, q, [[choose(q, 0, 'B')], [choose(q, 0, 'B')], [choose(q, 0, 'A')]]);
    const run = async (change: unknown) => {
      const queue = fakeQueue();
      const { digest } = await (await preview(lc, q, 0, change)).json<Preview>();
      const key = crypto.randomUUID();
      const body = { change, reason: 'x', digest };
      const withPush = testEnv({ UNICOU_PUSH_QUEUE: queue.queue, FCM_SERVICE_ACCOUNT: FCM });
      expect((await send(lc, q, 0, body, key, withPush)).status).toBe(200);
      // A resend does not tell anyone again.
      expect((await send(lc, q, 0, body, key, withPush)).status).toBe(200);
      return pushItems(queue.sent) as { event: string; user_id: string; course_id: string; ref_id: string }[];
    };
    // Not revealed yet: students cannot see the score, so nobody is told.
    expect(await run({ op: 'add_accepted', option_ids: opts(q, 0, 'B') })).toEqual([]);
    expect((await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders })).status).toBe(200);
    const off = await call('PATCH', '/me', { body: { notify_prefs: { score_change: false } }, headers: await bearer(b) });
    expect(off.status).toBe(200);
    const sent = await run({ op: 'set_key', option_ids: opts(q, 0, 'A') });
    expect(sent.map((m) => [m.event, m.user_id, m.ref_id])).toEqual([['regrade', a.id, q.id]]);
    expect(JSON.stringify(sent)).not.toContain('score');
    expect([b.id, c.id]).not.toContain(sent[0]?.user_id);
  });
});

/**
 * Replay (P1-24 acceptance): three past papers — multiple accepted answers, per-option partial credit, free points with hand grades —
 * corrected after the fact must end exactly where the same answers would have landed with the right key from the start,
 * and the totals must equal what the stored item scores add up to.
 */
describe('replay: a corrected paper equals one marked right the first time', () => {
  const single = (...correctLabels: string[]) => ({
    ...SINGLE,
    options: ['A', 'B', 'C'].map((label) => ({ label, is_correct: correctLabels.includes(label) })),
  });
  const multi = (...correctLabels: string[]) => ({
    ...MULTI,
    options: ['X', 'Y', 'Z'].map((label) => ({ label, is_correct: correctLabels.includes(label) })),
  });
  const text = (key: string) => ({ ...TEXT, correct_text: key });

  const cases = [
    {
      name: 'an accepted answer added to a text item',
      items: [single('A'), text('Taipei')],
      right: [single('A'), text('Taipei\n台北')],
      rule: 'all_or_nothing',
      corrections: [{ i: 1, change: { op: 'add_accepted', correct_text: '台北' } }],
    },
    {
      name: 'multiple choice with partial credit',
      items: [multi('X', 'Y'), single('A')],
      right: [multi('X', 'Z'), single('C')],
      rule: 'per_option',
      corrections: [
        { i: 0, change: { op: 'set_key', labels: ['X', 'Z'] } },
        { i: 1, change: { op: 'set_key', labels: ['C'] } },
      ],
    },
    {
      name: 'a key changed twice',
      items: [multi('X'), text('1')],
      right: [multi('Y', 'Z'), text('2\n台北')],
      rule: 'per_option',
      corrections: [
        { i: 0, change: { op: 'set_key', labels: ['Z'] } },
        { i: 1, change: { op: 'set_key', correct_text: '2' } },
        { i: 0, change: { op: 'set_key', labels: ['Y', 'Z'] } },
        { i: 1, change: { op: 'add_accepted', correct_text: '台北' } },
      ],
    },
  ];

  it.each(cases)('$name', async ({ items, right, rule, corrections }) => {
    const lc = await liveCourse(5);
    const exam = { multi_scoring: rule };
    const papers = (q: Exam) =>
      [
        ['A', ['X', 'Y'], 'Taipei'],
        ['B', ['X', 'Z'], '台北'],
        ['C', ['Y', 'Z'], '2'],
        ['A', ['X'], '1'],
        ['C', ['X', 'Y', 'Z'], 'none'],
      ].map(([one, many, written]) =>
        q.items.map((it, i) =>
          it.type === 'single'
            ? choose(q, i, one as string)
            : it.type === 'multi'
              ? choose(q, i, ...(many as string[]))
              : write(q, i, written as string),
        ),
      );
    const old = await createExam(lc, items, { exam });
    await sit(lc, old, papers(old));
    const reference = await createExam(lc, right, { exam });
    await sit(lc, reference, papers(reference));
    for (const { i, change } of corrections) {
      const { labels, ...rest } = change as { op: string; labels?: string[] };
      await correct(lc, old, i, labels === undefined ? rest : { ...rest, option_ids: opts(old, i, ...labels) });
    }
    const scores = async (q: Exam) => [...(await totals(q))].map(([user, s]) => [user, s.total_score, s.status]);
    expect(await scores(old)).toEqual(await scores(reference));
    // Zero difference between each total, the item scores under it, and the last correction's record of it.
    const { results } = await d1
      .prepare(
        `SELECT s.total_score, ROUND(COALESCE(SUM(r.score), 0)::numeric, 2) AS summed FROM submissions s
       LEFT JOIN responses r ON r.submission_id = s.id WHERE s.activity_id = ? GROUP BY s.id`,
      )
      .bind(old.id)
      .all<{ total_score: number; summed: number }>();
    for (const r of results) expect(r.total_score).toBe(r.summed);
    const stats = async (q: Exam) =>
      (await (await call('GET', `/activities/${q.id}/exam-stats`, { headers: lc.staffHeaders })).json<{ average: number }>()).average;
    expect(await stats(old)).toBe(await stats(reference));
  });
});

describe('versions of the published scores (SDD §22.58.5)', () => {
  interface Version {
    version_no: number;
    reason: string;
    correction_id: string | null;
    actor_name: string | null;
    hash: string;
    changed: number | null;
  }
  const reveal = async (lc: LiveCourse, q: Exam, revealed = true) => {
    expect((await call('PATCH', `/activities/${q.id}/live`, { body: { revealed }, headers: lc.staffHeaders })).status).toBe(200);
  };
  const versions = async (lc: LiveCourse, q: Exam) =>
    (await (await call('GET', `/activities/${q.id}/corrections`, { headers: lc.staffHeaders })).json<{ versions: Version[] }>()).versions
      .slice()
      .reverse();
  const rowCounts = async (q: Exam) =>
    (
      await d1
        .prepare(
          `SELECT COUNT(r.submission_id)::int AS n FROM score_versions v JOIN score_version_rows r ON r.version_id = v.id
            WHERE v.activity_id = ? GROUP BY v.version_no ORDER BY v.version_no`,
        )
        .bind(q.id)
        .all<{ n: number }>()
    ).results.map((r) => r.n);

  async function published(items: unknown[] = [SINGLE, ESSAY]) {
    const lc = await liveCourse(2);
    const q = await createExam(lc, items);
    await sit(lc, q, [
      [choose(q, 0, 'A'), write(q, 1, 'one')],
      [choose(q, 0, 'B'), write(q, 1, 'two')],
    ]);
    return { lc, q };
  }

  it('publishing keeps one, a republish without a change none, and each later change one', async () => {
    const { lc, q } = await published();
    const [a] = lc.students as [TestUser];
    expect(await versions(lc, q)).toEqual([]);
    await reveal(lc, q);
    await reveal(lc, q, false);
    await reveal(lc, q);
    expect(await versions(lc, q)).toMatchObject([{ version_no: 1, reason: 'published', correction_id: null, changed: null }]);
    expect((await versions(lc, q))[0]?.hash).toMatch(/^[0-9a-f]{64}$/);

    // One paper graded by hand: a version of that paper only.
    await grade(lc, q, a, 1, 7);
    await grade(lc, q, a, 1, 7);
    const c = await correct(lc, q, 0, { op: 'full_credit' });
    expect(await versions(lc, q)).toMatchObject([
      { version_no: 1 },
      { version_no: 2, reason: 'corrected', correction_id: null, changed: 1 },
      { version_no: 3, reason: 'corrected', correction_id: c.id, changed: 1 },
    ]);
    expect(await rowCounts(q)).toEqual([2, 1, 2]);
  });

  it('a grade given while the results are hidden is in the version of the next publish', async () => {
    const { lc, q } = await published();
    const [a] = lc.students as [TestUser];
    await grade(lc, q, a, 1, 3);
    expect(await versions(lc, q)).toEqual([]);
    await reveal(lc, q);
    await reveal(lc, q, false);
    await grade(lc, q, a, 1, 9);
    expect((await versions(lc, q)).length).toBe(1);
    await reveal(lc, q);
    expect(await versions(lc, q)).toMatchObject([{ version_no: 1 }, { version_no: 2, reason: 'published', changed: 1 }]);
  });

  it('results revealed while the exam was open are kept by the close', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc, [SINGLE]);
    await playQuestion(lc, q as unknown as Question);
    await handIn(lc.students[0] as TestUser, q, [choose(q, 0, 'A')]);
    await reveal(lc, q);
    expect(await versions(lc, q)).toEqual([]);
    await settle(lc, q);
    expect(await versions(lc, q)).toMatchObject([{ version_no: 1, reason: 'published', actor_name: null, changed: null }]);
  });

  it('a publish and a grade at the same moment leave the last score in the last version', async () => {
    const { lc, q } = await published();
    const [a] = lc.students as [TestUser];
    const r = await responseOf(q, a, 1);
    const other = await transaction();
    await other.run(`SELECT 1 FROM activities WHERE id = $1 FOR UPDATE`, [q.id]);
    const revealing = call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    await blocked();
    const grading = call('PATCH', `/responses/${r?.id}/grade`, { body: { score: 5, rev: r?.grade_rev }, headers: lc.staffHeaders });
    await blocked(2);
    await other.commit();
    expect([(await revealing).status, (await grading).status]).toEqual([200, 200]);
    const { results } = await d1
      .prepare(
        `SELECT DISTINCT ON (r.submission_id) r.total FROM score_versions v JOIN score_version_rows r ON r.version_id = v.id
          WHERE v.activity_id = ? AND r.user_id = ? ORDER BY r.submission_id, v.version_no DESC`,
      )
      .bind(q.id, a.id)
      .all<{ total: number }>();
    expect(results).toEqual([{ total: 9 }]);
  });

  it.each(['before', 'after'])('a correction given %s the publish at the same moment is in the last version', async (order) => {
    const { lc, q } = await published();
    const [a] = lc.students as [TestUser];
    const change = { op: 'full_credit' };
    const { digest } = await (await preview(lc, q, 0, change)).json<Preview>();
    const publish = () => call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    const apply = () => send(lc, q, 0, { change, reason: 'x', digest });
    const other = await transaction();
    await other.run(`SELECT 1 FROM activities WHERE id = $1 FOR UPDATE`, [q.id]);
    const first = order === 'before' ? apply() : publish();
    await blocked();
    const second = order === 'before' ? publish() : apply();
    await blocked(2);
    await other.commit();
    expect([(await first).status, (await second).status]).toEqual([200, 200]);
    expect((await versions(lc, q)).map((v) => v.reason)).toEqual(order === 'before' ? ['published'] : ['published', 'corrected']);
    const { results } = await d1
      .prepare(
        `SELECT DISTINCT ON (r.submission_id) r.total FROM score_versions v JOIN score_version_rows r ON r.version_id = v.id
          WHERE v.activity_id = ? AND r.user_id = ? ORDER BY r.submission_id, v.version_no DESC`,
      )
      .bind(q.id, a.id)
      .all<{ total: number }>();
    expect(results).toEqual([{ total: await totalOf(q, a) }]);
  });

  it('an exam published before there were versions starts with a whole one, and claims no change it cannot know', async () => {
    const { lc, q } = await published();
    const [a, b] = lc.students as [TestUser, TestUser];
    await reveal(lc, q);
    // As such an exam stands: published, and no version.
    await d1.prepare(`DELETE FROM score_versions WHERE activity_id = ?`).bind(q.id).run();
    await grade(lc, q, a, 1, 7);
    expect(await versions(lc, q)).toMatchObject([{ version_no: 1, reason: 'corrected', changed: null }]);
    expect(await rowCounts(q)).toEqual([2]);
    for (const s of [a, b]) {
      const seen = await (
        await call('GET', `/activities/${q.id}/corrections`, { headers: await bearer(s) })
      ).json<{ results: unknown[]; questions: { changes: unknown[] }[] }>();
      expect(seen.results).toEqual([]);
      expect(seen.questions.map((x) => x.changes)).toEqual([[], []]);
    }
  });

  it('staff take one version out as CSV; students see no versions', async () => {
    const { lc, q } = await published();
    const [a] = lc.students as [TestUser];
    await reveal(lc, q);
    await grade(lc, q, a, 1, 7);
    const student = await (await call('GET', `/activities/${q.id}/corrections`, { headers: await bearer(a) })).json<object>();
    expect(student).not.toHaveProperty('versions');
    const env_ = testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue });
    const ask = (version_no: number) =>
      call('POST', `/courses/${lc.cid}/exports`, {
        body: { kind: 'exam_scores', format: 'csv', params: { activity_id: q.id, version_no } },
        headers: lc.staffHeaders,
        env: env_,
      });
    expect(await errCode(await ask(3))).toBe('common.errValidation');
    const lines = async (version_no: number) => {
      const res = await ask(version_no);
      expect(res.status).toBe(202);
      const { id } = await res.json<{ id: string }>();
      expect(await processExport(env, id, 1)).toBe('done');
      const done = await d1.prepare(`SELECT r2_key FROM export_jobs WHERE id = ?`).bind(id).first<{ r2_key: string }>();
      return ((await (await env.UNICOU_R2_EXPORTS.get(done?.r2_key ?? ''))?.text()) ?? '').trim().split('\n');
    };
    const [v1, v2] = [await lines(1), await lines(2)];
    expect(v1.length).toBe(v2.length);
    expect(v1).not.toEqual(v2);
  });
});

describe('evidence and appeals (SDD §22.58.6, §22.58.7)', () => {
  interface Mine {
    appeals_until: number | null;
    questions: {
      item_id: string;
      score: number | null;
      by: string | null;
      can_appeal: boolean;
      changes: { from: number | null; to: number | null; reason: string | null }[];
      appeal: { status: string; answer: string | null } | null;
    }[];
  }
  const reveal = async (lc: LiveCourse, q: Exam) => {
    expect((await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders })).status).toBe(200);
  };
  const mine = async (s: TestUser, q: Exam) =>
    (await call('GET', `/activities/${q.id}/corrections`, { headers: await bearer(s) })).json<Mine>();
  const body = { category: 'grading', text: 'Please read the second line again.' };
  const appeal = async (s: TestUser, q: Exam, i: number, over: Record<string, unknown> = {}, key = crypto.randomUUID()) =>
    call('POST', `/activities/${q.id}/items/${item(q, i)}/appeals`, {
      body: { ...body, ...over },
      headers: { ...(await bearer(s)), 'Idempotency-Key': key },
    });
  const answer = (lc: LiveCourse, q: Exam, id: string, decision: string, text = '') =>
    call('PATCH', `/activities/${q.id}/appeals/${id}`, { body: { decision, text }, headers: lc.staffHeaders });
  const list = async (lc: LiveCourse, q: Exam) =>
    (await call('GET', `/activities/${q.id}/appeals`, { headers: lc.staffHeaders })).json<{
      enabled: boolean;
      results: { id: string; user_id: string; status: string; item_no: number }[];
    }>();

  async function published() {
    const lc = await liveCourse(2);
    const q = await createExam(lc, [SINGLE, ESSAY]);
    await sit(lc, q, [
      [choose(q, 0, 'A'), write(q, 1, 'one')],
      [choose(q, 0, 'B'), write(q, 1, 'two')],
    ]);
    const [a, b] = lc.students as [TestUser, TestUser];
    await grade(lc, q, a, 1, 6);
    await reveal(lc, q);
    return { lc, q, a, b };
  }

  it('says how each question was scored and what a later version changed, without any key', async () => {
    const { lc, q, a } = await published();
    expect((await mine(a, q)).questions).toMatchObject([
      { score: 4, by: 'key', changes: [], can_appeal: true, appeal: null },
      { score: 6, by: 'person', changes: [] },
    ]);
    await correct(lc, q, 0, { op: 'set_key', option_ids: opts(q, 0, 'C') });
    const after = await mine(a, q);
    expect(after.questions[0]).toMatchObject({ score: 0, by: 'key', changes: [{ from: 4, to: 0, reason: 'answer key was wrong' }] });
    expect(JSON.stringify(after.questions)).not.toContain('is_correct');
    await correct(lc, q, 0, { op: 'full_credit' });
    expect((await mine(a, q)).questions[0]).toMatchObject({ score: 4, by: 'full' });
  });

  it('keeps one open appeal per question, and takes another only after that score changed', async () => {
    const { lc, q, a, b } = await published();
    const key = crypto.randomUUID();
    const first = await appeal(a, q, 1, {}, key);
    expect(first.status).toBe(201);
    const { id } = await first.json<{ id: string }>();
    expect((await appeal(a, q, 1, {}, key)).headers.get('Idempotent-Replayed')).toBe('true');
    expect(await errCode(await appeal(a, q, 1))).toBe('exam.errAppealPending');
    expect(await errCode(await appeal(a, q, 0, { text: 'too short' }))).toBe('common.errValidation');
    expect((await list(lc, q)).results).toMatchObject([{ id, user_id: a.id, item_no: 2, status: 'open' }]);
    // Nobody else's: the other student sees nothing of it and may not read the list.
    expect((await mine(b, q)).questions.map((x) => x.appeal)).toEqual([null, null]);
    expect((await call('GET', `/activities/${q.id}/appeals`, { headers: await bearer(b) })).status).toBe(403);
    expect((await appeal(await createUser(), q, 1)).status).toBe(404);

    expect(await errCode(await answer(lc, q, id, 'rejected'))).toBe('common.errValidation');
    expect((await answer(lc, q, id, 'accepted')).status).toBe(200);
    expect(await errCode(await answer(lc, q, id, 'rejected', 'no'))).toBe('exam.errAppealAnswered');
    // Accepting changes no score.
    expect((await mine(a, q)).questions[1]).toMatchObject({ score: 6, can_appeal: false, appeal: { status: 'accepted' } });
    expect(await errCode(await appeal(a, q, 1))).toBe('exam.errAppealUnavailable');
    await grade(lc, q, a, 1, 8);
    expect((await mine(a, q)).questions[1]).toMatchObject({ can_appeal: true });
    expect((await appeal(a, q, 1)).status).toBe(201);
  });

  it('two sends at once make one appeal', async () => {
    const { lc, q, a } = await published();
    const res = await Promise.all([appeal(a, q, 0), appeal(a, q, 0)]);
    expect(res.map((r) => r.status).sort()).toEqual([201, 409]);
    expect((await list(lc, q)).results.length).toBe(1);
  });

  it('is closed 14 days after the newest publication, when switched off, when hidden, and in an archived course', async () => {
    const { lc, q, a } = await published();
    const refused = async () => errCode(await appeal(a, q, 0));
    const off = (enabled: boolean) => call('PUT', `/activities/${q.id}/appeal-settings`, { body: { enabled }, headers: lc.staffHeaders });
    expect((await off(false)).status).toBe(200);
    expect(await refused()).toBe('exam.errAppealUnavailable');
    expect((await list(lc, q)).enabled).toBe(false);
    await off(true);
    // Audited when the value changes, not when it is sent again.
    await off(true);
    const audits = await d1
      .prepare(`SELECT COUNT(*)::int AS n FROM audit_events WHERE action = 'exam.appeal_settings' AND target_id = ?`)
      .bind(q.id)
      .first<{ n: number }>();
    expect(audits?.n).toBe(2);
    const age = 15 * 86_400_000;
    await d1.prepare(`UPDATE score_versions SET created_at = created_at - ? WHERE activity_id = ?`).bind(age, q.id).run();
    expect(await refused()).toBe('exam.errAppealUnavailable');
    // A new publication of the paper opens it again.
    await grade(lc, q, a, 1, 7);
    expect((await mine(a, q)).questions[0]?.can_appeal).toBe(true);
    await d1.prepare(`UPDATE courses SET archived_at = ? WHERE id = ?`).bind(Date.now(), lc.cid).run();
    expect(await refused()).toBe('courses.errArchived');
    expect((await off(false)).status).toBe(409);
    expect((await mine(a, q)).questions[0]?.can_appeal).toBe(false);
    await d1.prepare(`UPDATE courses SET archived_at = NULL WHERE id = ?`).bind(lc.cid).run();
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: false }, headers: lc.staffHeaders });
    expect(await refused()).toBe('exam.errAppealUnavailable');
    expect((await mine(a, q)).questions).toEqual([]);
  });

  it('moves with a merged account', async () => {
    const { lc, q, a } = await published();
    expect((await appeal(a, q, 0)).status).toBe(201);
    const survivor = await createUser();
    await mergeData(env, survivor.id, a.id, {});
    expect((await list(lc, q)).results).toMatchObject([{ user_id: survivor.id }]);
    expect((await mine(survivor, q)).questions[0]?.appeal).toMatchObject({ status: 'open' });
  });
});
