import { d1 } from '../pg';
/**
 * Scored exams (M5-B06): T-EXAM-01～06, S-EXAM-01～02 — decimal points, per-student order (order_seed),
 * multi-choice scoring (D-06), whole-paper hand-in, settle with scores (incl. DO restarts), manual grading
 * with grade_rev, exam statistics, explanation files after reveal, exam_scores export.
 */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { processExport } from '../../src/services/exports/exports';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  connect,
  drainAlarms,
  evictDurableObject,
  hello,
  liveCourse,
  playQuestion,
  unitPhase,
  uploadFile,
  type LiveCourse,
  type Question,
} from '../helpers/live';

interface ExamItem {
  id: string;
  type: string;
  points: number | null;
  explanation_file_id: string | null;
  options: { id: string; label: string; is_correct?: boolean }[];
}
interface Exam {
  id: string;
  status: string;
  rev: number;
  items: ExamItem[];
  exam: Record<string, unknown>;
  total_points: number;
}

const ITEMS = [
  {
    type: 'single',
    prompt: 'Capital of Taiwan?',
    points: 2.5,
    options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }, { label: 'Hsinchu' }],
  },
  {
    type: 'multi',
    prompt: 'Even numbers',
    points: 4,
    options: [{ label: '2', is_correct: true }, { label: '3' }, { label: '4', is_correct: true }, { label: '5' }],
  },
  { type: 'text', prompt: 'Explain.', points: 3.5 },
];

async function createExam(lc: LiveCourse, over: Record<string, unknown> = {}, items: unknown[] = ITEMS): Promise<Exam> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Midterm', items, ...over },
    headers: lc.staffHeaders,
  });
  if (res.status !== 201) throw new Error(`createExam ${res.status} ${await res.text()}`);
  return res.json();
}

const optId = (q: Exam, item: number, label: string) => q.items[item]?.options.find((o) => o.label === label)?.id ?? '';
const itemId = (q: Exam, i: number) => q.items[i]?.id ?? '';

async function handIn(student: TestUser, q: { id: string }, answers: unknown[], key: string = crypto.randomUUID()) {
  return call('POST', `/activities/${q.id}/submission`, {
    body: { answers },
    headers: { ...(await bearer(student)), 'Idempotency-Key': key },
  });
}

async function settle(lc: LiveCourse, q: { id: string }) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
  const row = await d1.prepare(`SELECT status FROM activities WHERE id = ?`).bind(q.id).first<{ status: string }>();
  expect(row?.status).toBe('closed');
}

async function subOf(aid: string, uid: string) {
  return d1
    .prepare(
      `SELECT id, status, auto_score, manual_score, total_score, order_seed, started_at, submitted_at FROM submissions WHERE activity_id = ? AND respondent_key = ?`,
    )
    .bind(aid, `u:${uid}`)
    .first<Record<string, number | string | null>>();
}

async function responseOf(aid: string, uid: string, item: string) {
  return d1
    .prepare(`SELECT id, score, graded_by, grade_rev, rev FROM responses WHERE activity_id = ? AND user_id = ? AND item_id = ?`)
    .bind(aid, uid, item)
    .first<{ id: string; score: number | null; graded_by: string | null; grade_rev: number; rev: number }>();
}

const statsRev = async (cid: string) =>
  (await d1.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(cid).first<{ stats_rev: number }>())?.stats_rev ?? 0;

describe('creating exams (T-EXAM-01/02/04)', () => {
  it('decimal points, settings, total; never anonymous or group; ready needs points and a key', async () => {
    const lc = await liveCourse(0);
    const q = await createExam(lc, { exam: { shuffle_items: true, shuffle_options: true, multi_scoring: 'per_option' } });
    expect(q).toMatchObject({
      kind: 'exam',
      status: 'ready',
      total_points: 10,
      exam: { shuffle_items: true, shuffle_options: true, multi_scoring: 'per_option' },
    });
    expect(q.items.map((i) => i.points)).toEqual([2.5, 4, 3.5]);
    // Defaults (D-06: all-or-nothing).
    expect((await createExam(lc)).exam).toEqual({
      shuffle_items: false,
      shuffle_options: false,
      multi_scoring: 'all_or_nothing',
      monitor: false,
      monitor_fullscreen: false,
      cover_on_blur: false,
      watermark: false,
      draw_groups: [],
      page_size: null,
      review: 'full',
      timing: 'class',
      latest_end_at: null,
      score_on_submit: false,
    });

    const fields = async (over: Record<string, unknown>, items: unknown[] = ITEMS) =>
      (
        await (
          await call('POST', `/courses/${lc.cid}/activities`, {
            body: { kind: 'exam', title: 'Quiz', items, ...over },
            headers: lc.staffHeaders,
          })
        ).json<{ error: { fields?: Record<string, string> } }>()
      ).error.fields;
    expect(await fields({ anonymous: true })).toMatchObject({ anonymous: 'exam.validation.notAnonymous' });
    expect(await fields({ answer_mode: 'group' })).toMatchObject({ answer_mode: 'exam.validation.individualOnly' });
    expect(await fields({}, [{ ...ITEMS[2], points: 1.234 }])).toMatchObject({ 'items.0.points': 'exam.validation.scorePrecision' });
    expect(await fields({}, [{ ...ITEMS[2], points: -1 }])).toMatchObject({ 'items.0.points': 'exam.validation.scoreRange' });
    expect(await fields({}, [{ ...ITEMS[2], points: undefined }])).toMatchObject({ 'items.0.points': 'exam.validation.pointsRequired' });
    expect(await fields({}, [{ ...ITEMS[0], options: [{ label: 'a' }, { label: 'b' }] }])).toMatchObject({
      'items.0.options': 'exam.validation.keyRequired',
    });
    expect(await fields({ exam: { multi_scoring: 'negative' } })).toMatchObject({ 'exam.multi_scoring': 'exam.validation.multiScoring' });
    // A draft may be incomplete.
    const draft = await createExam(lc, { status: 'draft' }, [{ type: 'text', prompt: '' }]);
    expect(draft.status).toBe('draft');
    // Never anonymous through PUT either; settings are editable while ready.
    const put = await call('PUT', `/activities/${q.id}`, { body: { rev: q.rev, anonymous: true }, headers: lc.staffHeaders });
    expect(await errCode(put)).toBe('common.errValidation');
    const edited = await call('PUT', `/activities/${q.id}`, {
      body: { rev: q.rev, exam: { multi_scoring: 'all_or_nothing' } },
      headers: lc.staffHeaders,
    });
    expect(await edited.json()).toMatchObject({ exam: { shuffle_items: false, multi_scoring: 'all_or_nothing' } });
    const dup = await (await call('POST', `/activities/${q.id}/duplicate`, { headers: lc.staffHeaders })).json<Exam>();
    expect(dup).toMatchObject({ kind: 'exam', total_points: 10, exam: { multi_scoring: 'all_or_nothing' } });
    expect(dup.items.map((i) => i.points)).toEqual([2.5, 4, 3.5]);
  });

  it('cover and watermark: off when missing, kept when an older App leaves them out', async () => {
    const lc = await liveCourse(0);
    const q = await createExam(lc, { exam: { monitor: true } });
    expect(q.exam).toMatchObject({ cover_on_blur: false, watermark: false });
    const save = async (rev: number, exam: Record<string, unknown>) => {
      const res = await call('PUT', `/activities/${q.id}`, { body: { rev, exam }, headers: lc.staffHeaders });
      expect(res.status).toBe(200);
      return res.json<Exam>();
    };
    const on = await save(q.rev, { monitor: true, cover_on_blur: true, watermark: true });
    expect(on.exam).toMatchObject({ cover_on_blur: true, watermark: true });
    expect((await save(on.rev, { monitor: true })).exam).toMatchObject({ cover_on_blur: true, watermark: true });
  });
});

describe('taking an exam (S-EXAM-01, T-EXAM-02)', () => {
  it('per-student stable order; opening starts the paper; no key or explanation before reveal', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const many = Array.from({ length: 8 }, (_, k) => ({
      type: 'single',
      prompt: `Q${k}`,
      points: 1,
      options: [{ label: 'a', is_correct: true }, { label: 'b' }, { label: 'c' }, { label: 'd' }, { label: 'e' }],
    }));
    const q = await createExam(lc, { exam: { shuffle_items: true, shuffle_options: true } }, many);
    await playQuestion(lc, q as unknown as Question);
    const view = async (s: TestUser) =>
      (await call('GET', `/activities/${q.id}`, { headers: await bearer(s) })).json<
        Exam & { order_seed: number; my_submission: { status: string; started_at: number } | null }
      >();
    const a1 = await view(s1);
    const a1again = await view(s1);
    const a2 = await view(s2);
    const order = (v: Exam) => v.items.map((i) => `${i.id}:${i.options.map((o) => o.id).join(',')}`);
    expect(order(a1again)).toEqual(order(a1)); // stable across reloads
    expect(a1.order_seed).toBe(a1again.order_seed);
    expect(a1.order_seed).not.toBe(a2.order_seed);
    expect(new Set(a1.items.map((i) => i.id))).toEqual(new Set(q.items.map((i) => i.id)));
    expect(order(a1)).not.toEqual(order(q)); // 8 items × 5 options: shuffled with overwhelming probability
    expect(order(a1)).not.toEqual(order(a2));
    expect(a1.items[0]?.options[0]).not.toHaveProperty('is_correct');
    expect(a1.items[0]).toMatchObject({ points: 1, explanation_file_id: null });
    expect(a1.my_submission).toMatchObject({ status: 'in_progress' });
    expect(a1again.my_submission?.started_at).toBe(a1.my_submission?.started_at);
    // Staff see the canonical order with the key.
    const staffView = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<Exam>();
    expect(order(staffView)).toEqual(order(q));
    expect(staffView.items[0]?.options[0]?.is_correct).toBe(true);
    // The seed reaches D1 with the paper.
    await settle(lc, q);
    expect(await subOf(q.id, s1.id)).toMatchObject({ status: 'in_progress', order_seed: a1.order_seed, total_score: null });
  });

  it('whole-paper hand-in: /responses refused, blank allowed, once, idempotent, final even with allow_revise', async () => {
    const lc = await liveCourse(3);
    const [s1 = lc.teacher, s2 = lc.teacher, s3 = lc.teacher] = lc.students;
    const q = await createExam(lc);
    await playQuestion(lc, q as unknown as Question);
    const single = await call('POST', `/activities/${q.id}/responses`, {
      body: { item_id: itemId(q, 0), answer: { options: [optId(q, 0, 'Taipei')] } },
      headers: { ...(await bearer(s1)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(await errCode(single)).toBe('live.errKindMismatch');
    // A blank paper is a valid hand-in.
    const blank = await handIn(s3, q, []);
    expect(blank.status).toBe(200);
    const bad = await handIn(s1, q, [{ item_id: itemId(q, 0), answer: { options: [optId(q, 1, '2')] } }]);
    expect(await bad.json()).toMatchObject({
      error: { code: 'live.errInvalidAnswer', fields: { 'answers.0.answer.options': 'live.validation.invalidAnswer' } },
    });
    const key = crypto.randomUUID();
    const answers = [
      { item_id: itemId(q, 0), answer: { options: [optId(q, 0, 'Taipei')] } },
      { item_id: itemId(q, 2), answer: { text: 'Because.' } },
    ];
    const ok = await handIn(s1, q, answers, key);
    expect(ok.status).toBe(200);
    const body = await ok.json<{ submission_id: string; rev: number; answers: unknown[] }>();
    expect(body).toMatchObject({ rev: 1, revise_allowed: false });
    expect(body.answers).toHaveLength(2);
    expect(body).not.toHaveProperty('score');
    const replay = await handIn(s1, q, answers, key);
    expect(replay.headers.get('Idempotent-Replayed')).toBe('true');
    expect(await errCode(await handIn(s1, q, answers))).toBe('live.errAlreadyAnswered');
    // SDD §22.94: an exam has no revising; the switch of an older App is taken and does nothing.
    const live = await call('PATCH', `/activities/${q.id}/live`, { body: { allow_revise: true }, headers: lc.staffHeaders });
    expect(live.status).toBe(200);
    expect(await live.json()).toMatchObject({ allow_revise: false });
    const again = await handIn(s1, q, [{ item_id: itemId(q, 0), answer: { options: [optId(q, 0, 'Tainan')] } }]);
    expect(await errCode(again)).toBe('live.errAlreadyAnswered');
    expect((await handIn(s2, q, answers)).status).toBe(200);
    // A set still needs at least one answer.
    const setRes = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { kind: 'set', items: [{ type: 'text', prompt: 'x' }] },
      headers: lc.staffHeaders,
    });
    const set = await setRes.json<{ id: string }>();
    await playQuestion(lc, set as Question);
    expect(await (await handIn(s1, set, [])).json()).toMatchObject({ error: { fields: { answers: 'live.validation.answersRequired' } } });
  });
});

describe('scoring and settle (T-EXAM-03/04, D-06)', () => {
  it('all-or-nothing vs per-option multi scoring land in D1 with totals and status', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    for (const rule of ['all_or_nothing', 'per_option'] as const) {
      const q = await createExam(lc, { exam: { multi_scoring: rule } }, ITEMS.slice(0, 2));
      await playQuestion(lc, q as unknown as Question);
      // s1: single right, multi {2} (half the key, 3 of 4 options judged right); s2: single wrong, multi exact.
      await handIn(s1, q, [
        { item_id: itemId(q, 0), answer: { options: [optId(q, 0, 'Taipei')] } },
        { item_id: itemId(q, 1), answer: { options: [optId(q, 1, '2')] } },
      ]);
      await handIn(s2, q, [
        { item_id: itemId(q, 0), answer: { options: [optId(q, 0, 'Tainan')] } },
        { item_id: itemId(q, 1), answer: { options: [optId(q, 1, '2'), optId(q, 1, '4')] } },
      ]);
      await settle(lc, q);
      const multi1 = rule === 'per_option' ? 3 : 0; // 4 × 3/4
      expect(await subOf(q.id, s1.id)).toMatchObject({
        status: 'graded',
        auto_score: 2.5 + multi1,
        manual_score: null,
        total_score: 2.5 + multi1,
      });
      expect(await subOf(q.id, s2.id)).toMatchObject({ status: 'graded', auto_score: 4, total_score: 4 });
      expect((await responseOf(q.id, s1.id, itemId(q, 1)))?.score).toBe(multi1);
    }
  });

  it('a DO restart mid-flush still lands every score (settle restart)', async () => {
    const lc = await liveCourse(3);
    const q = await createExam(lc);
    await playQuestion(lc, q as unknown as Question);
    for (const s of lc.students)
      await handIn(s, q, [
        { item_id: itemId(q, 0), answer: { options: [optId(q, 0, 'Taipei')] } },
        { item_id: itemId(q, 1), answer: { options: [optId(q, 1, '2'), optId(q, 1, '4')] } },
        { item_id: itemId(q, 2), answer: { text: 'essay' } },
      ]);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await evictDurableObject(lc.stub);
    await drainAlarms(lc.stub, { max: 2 }); // seal + first flush turn
    await evictDurableObject(lc.stub);
    await drainAlarms(lc.stub);
    expect(await unitPhase(lc.stub, q.id)).toBe('closed');
    for (const s of lc.students)
      // Text answered, not graded yet → submitted with the automatic part only.
      expect(await subOf(q.id, s.id)).toMatchObject({ status: 'submitted', auto_score: 6.5, manual_score: null, total_score: 6.5 });
    const n = await d1.prepare(`SELECT submission_count, response_count FROM activities WHERE id = ?`).bind(q.id).first();
    expect(n).toMatchObject({ submission_count: 3, response_count: 9 });
  });
});

describe('grading (T-EXAM-05)', () => {
  it('only when closed; manual items only; ≤ points; grade_rev lock; recomputes the paper; stats_rev; audit', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await createExam(lc);
    await playQuestion(lc, q as unknown as Question);
    await handIn(s1, q, [
      { item_id: itemId(q, 0), answer: { options: [optId(q, 0, 'Taipei')] } },
      { item_id: itemId(q, 2), answer: { text: 'essay one' } },
    ]);
    await handIn(s2, q, [{ item_id: itemId(q, 2), answer: { text: 'essay two' } }]);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    // While settling the responses are not in D1 yet; once settled grading opens up.
    await drainAlarms(lc.stub);
    const text1 = await responseOf(q.id, s1.id, itemId(q, 2));
    const choice1 = await responseOf(q.id, s1.id, itemId(q, 0));
    const grade = (rid: string, body: unknown, h = lc.staffHeaders) => call('PATCH', `/responses/${rid}/grade`, { body, headers: h });
    expect(await errCode(await grade(choice1?.id ?? '', { score: 1, rev: 0 }))).toBe('exam.errAutoScored');
    const over = await grade(text1?.id ?? '', { score: 3.6, rev: 0 });
    expect(await over.json()).toMatchObject({ error: { fields: { score: 'exam.validation.scoreAbovePoints' }, points: 3.5 } });
    expect(await errCode(await grade(text1?.id ?? '', { score: 1, rev: 0 }, await bearer(s1)))).toBe('common.errForbidden');

    const before = await statsRev(lc.cid);
    const res = await grade(text1?.id ?? '', { score: 3.25, rev: 0 });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({
      response_id: text1?.id,
      score: 3.25,
      graded_by: lc.teacher.id,
      grade_rev: 1,
      points: 3.5,
      submission: { status: 'graded', auto_score: 2.5, manual_score: 3.25, total_score: 5.75 },
    });
    expect(await statsRev(lc.cid)).toBe(before + 1);
    // The answer revision (flush/verify) is untouched.
    expect((await responseOf(q.id, s1.id, itemId(q, 2)))?.rev).toBe(text1?.rev);
    const stale = await grade(text1?.id ?? '', { score: 2, rev: 0 });
    expect(stale.status).toBe(409);
    expect(await stale.json()).toMatchObject({ error: { code: 'common.errConflict', current_rev: 1 } });
    // Clearing the grade puts the paper back to submitted.
    expect(await (await grade(text1?.id ?? '', { score: null, rev: 1 })).json()).toMatchObject({
      score: null,
      graded_by: null,
      grade_rev: 2,
      submission: { status: 'submitted', manual_score: null, total_score: 2.5 },
    });
    const audits = await d1
      .prepare(`SELECT COUNT(*) AS n FROM audit_events WHERE action = 'exam.grade' AND target_id = ?`)
      .bind(text1?.id)
      .first<{ n: number }>();
    expect(audits?.n).toBe(2);

    // Bulk: one item for the whole class; a stale row is reported, the rest apply.
    const text2 = await responseOf(q.id, s2.id, itemId(q, 2));
    const bulk = await call('POST', `/activities/${q.id}/grades:bulk`, {
      body: {
        item_id: itemId(q, 2),
        grades: [
          { response_id: text1?.id, score: 3, rev: 0 },
          { response_id: text2?.id, score: 1.5, rev: 0 },
        ],
      },
      headers: lc.staffHeaders,
    });
    expect(bulk.status).toBe(200);
    expect(await bulk.json()).toMatchObject({
      updated: 1,
      results: [{ response_id: text2?.id, score: 1.5, grade_rev: 1 }],
      conflicts: [{ response_id: text1?.id, current_rev: 2 }],
    });
    expect(await subOf(q.id, s2.id)).toMatchObject({ status: 'graded', auto_score: 0, manual_score: 1.5, total_score: 1.5 });
    const badBulk = await call('POST', `/activities/${q.id}/grades:bulk`, {
      body: { item_id: itemId(q, 2), grades: [{ response_id: choice1?.id, score: 1, rev: 0 }] },
      headers: lc.staffHeaders,
    });
    expect(await badBulk.json()).toMatchObject({ error: { fields: { 'grades.0.response_id': 'exam.validation.responseNotInItem' } } });
    const choiceBulk = await call('POST', `/activities/${q.id}/grades:bulk`, {
      body: { item_id: itemId(q, 0), grades: [{ response_id: choice1?.id, score: 1, rev: 0 }] },
      headers: lc.staffHeaders,
    });
    expect(await errCode(choiceBulk)).toBe('exam.errAutoScored');

    // Grading list per item (T-EXAM-05) and per student carries score and grade_rev.
    const list = await (
      await call('GET', `/activities/${q.id}/responses?item=${itemId(q, 2)}`, { headers: lc.staffHeaders })
    ).json<{ results: { response_id: string; score: number | null; grade_rev: number }[] }>();
    expect(list.results.find((r) => r.response_id === text2?.id)).toMatchObject({ score: 1.5, grade_rev: 1 });
    const one = await (
      await call('GET', `/activities/${q.id}/responses?user=${s1.id}`, { headers: lc.staffHeaders })
    ).json<{ results: { user_id: string }[] }>();
    expect(one.results).toHaveLength(2);
    expect(one.results.every((r) => r.user_id === s1.id)).toBe(true);
  });

  it('of two graders at once one wins; only a grade that applied leaves an audit row', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await createExam(lc);
    await playQuestion(lc, q as unknown as Question);
    for (const s of [s1, s2]) await handIn(s, q, [{ item_id: itemId(q, 2), answer: { text: 'x' } }]);
    await settle(lc, q);
    const r1 = (await responseOf(q.id, s1.id, itemId(q, 2)))?.id ?? '';
    const r2 = (await responseOf(q.id, s2.id, itemId(q, 2)))?.id ?? '';
    const audits = async (action: string) =>
      (
        await d1
          .prepare(`SELECT details_json FROM audit_events WHERE course_id = ? AND action = ? ORDER BY created_at, id`)
          .bind(lc.cid, action)
          .all<{ details_json: string }>()
      ).results.map((r) => JSON.parse(r.details_json) as Record<string, unknown>);
    const one = (score: number, rev = 0) => call('PATCH', `/responses/${r1}/grade`, { body: { score, rev }, headers: lc.staffHeaders });
    const both = await Promise.all([one(1), one(2), one(3)]);
    expect(both.map((r) => r.status).sort()).toEqual([200, 409, 409]);
    const won = [1, 2, 3][both.findIndex((r) => r.status === 200)];
    expect(await responseOf(q.id, s1.id, itemId(q, 2))).toMatchObject({ score: won, grade_rev: 1 });
    expect(await subOf(q.id, s1.id)).toMatchObject({ manual_score: won });
    expect(await audits('exam.grade')).toEqual([expect.objectContaining({ user_id: s1.id, from: null, to: won })]);

    const bulk = async (rows: { id: string; rev: number }[]) => {
      const grades = rows.map(({ id, rev }) => ({ response_id: id, score: 2, rev }));
      const res = await call('POST', `/activities/${q.id}/grades:bulk`, {
        body: { item_id: itemId(q, 2), grades },
        headers: lc.staffHeaders,
      });
      return res.json<{ updated: number; conflicts: { response_id: string; current_rev: number }[] }>();
    };
    const lost = [{ response_id: r1, current_rev: 1 }];
    expect(await bulk([{ id: r1, rev: 0 }])).toMatchObject({ updated: 0, results: [], conflicts: lost });
    expect(await audits('exam.grade_bulk')).toEqual([]);
    const mixed = [
      { id: r1, rev: 0 },
      { id: r2, rev: 0 },
    ];
    const two = await Promise.all([bulk(mixed), bulk(mixed)]);
    expect(two.map((r) => r.updated).sort()).toEqual([0, 1]);
    expect(two.find((r) => r.updated === 1)?.conflicts).toEqual(lost);
    expect(await audits('exam.grade_bulk')).toEqual([{ item_id: itemId(q, 2), count: 1 }]);

    // One of each at the same moment, on the same answer.
    const [single, all] = await Promise.all([one(3, 1), bulk([{ id: r1, rev: 1 }])]);
    expect([single.status === 200, all.updated === 1].filter(Boolean)).toHaveLength(1);
    expect((await audits('exam.grade')).length + (await audits('exam.grade_bulk')).length).toBe(3);
  });

  it('grading asks who is calling before anything about the answer', async () => {
    const lc = await liveCourse(1);
    const other = await liveCourse(0);
    const [s1 = lc.teacher] = lc.students;
    const q = await createExam(lc);
    await playQuestion(lc, q as unknown as Question);
    await handIn(s1, q, [{ item_id: itemId(q, 2), answer: { text: 'x' } }]);
    await settle(lc, q);
    const rid = (await responseOf(q.id, s1.id, itemId(q, 2)))?.id ?? '';
    // The body is refused too (400): the answer to who is calling comes first.
    const grade = async (id: string, headers?: Record<string, string>) =>
      (await call('PATCH', `/responses/${id}/grade`, { body: { score: 'x' }, ...(headers ? { headers } : {}) })).status;
    expect(await grade(rid)).toBe(401);
    expect(await grade(rid, other.staffHeaders)).toBe(404);
    expect(await grade(rid, await bearer(s1))).toBe(403);
    expect(await grade(crypto.randomUUID(), lc.staffHeaders)).toBe(404);
    expect(await grade('nope', lc.staffHeaders)).toBe(404);
    expect(await grade(rid, lc.staffHeaders)).toBe(400);
    await d1.prepare(`UPDATE courses SET visible_to_students = 0 WHERE id = ?`).bind(lc.cid).run();
    expect(await grade(rid, await bearer(s1))).toBe(404);
    await d1.prepare(`UPDATE activities SET deleted_at = 1 WHERE id = ?`).bind(q.id).run();
    expect(await grade(rid, lc.staffHeaders)).toBe(404);
  });

  it('re-open keeps grades: what was handed in stays, a paper handed in only now is scored (SDD §10.3.7)', async () => {
    const lc = await liveCourse(3);
    const [s1 = lc.teacher, s2 = lc.teacher, s3 = lc.teacher] = lc.students;
    const q = await createExam(lc, { allow_revise: true });
    await playQuestion(lc, q as unknown as Question, { allow_revise: true });
    for (const s of [s1, s2]) await handIn(s, q, [{ item_id: itemId(q, 2), answer: { text: 'v1' } }]);
    await settle(lc, q);
    for (const s of [s1, s2]) {
      const r = await responseOf(q.id, s.id, itemId(q, 2));
      expect((await call('PATCH', `/responses/${r?.id}/grade`, { body: { score: 3, rev: 0 }, headers: lc.staffHeaders })).status).toBe(200);
    }
    await playQuestion(lc, q as unknown as Question, { allow_revise: true });
    expect(
      await errCode(
        await call('PATCH', `/responses/${(await responseOf(q.id, s1.id, itemId(q, 2)))?.id}/grade`, {
          body: { score: 1, rev: 1 },
          headers: lc.staffHeaders,
        }),
      ),
    ).toBe('live.errSettling');
    const second = [
      { item_id: itemId(q, 2), answer: { text: 'v2' } },
      { item_id: itemId(q, 0), answer: { options: [optId(q, 0, 'Taipei')] } },
    ];
    // SDD §22.94: a hand-in is final, also after a re-open.
    expect(await errCode(await handIn(s2, q, second))).toBe('live.errAlreadyAnswered');
    expect((await handIn(s3, q, second)).status).toBe(200);
    await settle(lc, q);
    expect(await responseOf(q.id, s1.id, itemId(q, 2))).toMatchObject({ score: 3, rev: 1 });
    expect(await responseOf(q.id, s2.id, itemId(q, 2))).toMatchObject({ score: 3, rev: 1 });
    expect(await responseOf(q.id, s3.id, itemId(q, 2))).toMatchObject({ score: null, graded_by: null, rev: 1 });
    expect(await subOf(q.id, s1.id)).toMatchObject({ status: 'graded', total_score: 3 });
    expect(await subOf(q.id, s2.id)).toMatchObject({ status: 'graded', total_score: 3 });
    expect(await subOf(q.id, s3.id)).toMatchObject({ status: 'submitted', auto_score: 2.5, manual_score: null, total_score: 2.5 });
  });
});

describe('live exam results (projector, SDD §22.9)', () => {
  it("staff get every item's stats; students see no class results or key while the paper is open, even revealed", async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await createExam(lc);
    const staff = (await connect(lc, lc.teacher)).socket;
    const w1 = (await connect(lc, s1)).socket;
    for (const ws of [staff, w1]) await hello(ws);
    if (!staff || !w1) throw new Error('sockets');
    await playQuestion(lc, q as unknown as Question);
    // s1 hands in; s2 has only started the paper.
    await call('GET', `/activities/${q.id}`, { headers: await bearer(s2) });
    await handIn(s1, q, [
      { item_id: itemId(q, 0), answer: { options: [optId(q, 0, 'Taipei')] } },
      { item_id: itemId(q, 1), answer: { options: [optId(q, 1, '2')] } },
      { item_id: itemId(q, 2), answer: { text: 'Because.' } },
    ]);
    // Revealing while open (the toggle exists for every kind): still nothing for the students until closed.
    expect((await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub, { max: 2 });

    const upd = await staff.next('stats.update');
    const items = upd.data.items as { item_id: string; answered_count: number; option_counts: Record<string, number> }[];
    expect(items.map((i) => i.item_id)).toEqual(q.items.map((i) => i.id));
    expect(items[0]?.option_counts[optId(q, 0, 'Taipei')]).toBe(1);
    expect(items[1]?.option_counts[optId(q, 1, '2')]).toBe(1);
    expect(items[2]?.answered_count).toBe(1);

    await w1.next('activity.updated');
    expect(w1.messages.filter((m) => m.type === 'stats.update')).toHaveLength(0);
    for (const m of w1.messages.filter((x) => x.type === 'activity.opened' || x.type === 'activity.updated')) {
      const its = (m.data.items ?? []) as { options: Record<string, unknown>[] }[];
      expect(its.every((i) => i.options.every((o) => !('is_correct' in o)))).toBe(true);
    }
    for (const s of [s1, s2]) {
      expect(await errCode(await call('GET', `/activities/${q.id}/stats`, { headers: await bearer(s) }))).toBe('live.errNotRevealed');
      const view = await (await call('GET', `/activities/${q.id}`, { headers: await bearer(s) })).json<Exam>();
      expect(view.items.every((i) => i.options.every((o) => !('is_correct' in o)))).toBe(true);
    }
    // Nor marks on the handed-in paper while it is open.
    const mineOpen = await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s1) })
    ).json<{ results: Record<string, unknown>[] }>();
    expect(mineOpen.results.length).toBeGreaterThan(0);
    expect(mineOpen.results.every((r) => !('is_correct' in r) && !('score' in r))).toBe(true);
    const staffStats = await (
      await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders })
    ).json<{
      stats: { items: unknown[] };
    }>();
    expect(staffStats.stats.items).toHaveLength(3);
    // Closed and revealed: the class's results are open to students.
    await settle(lc, q);
    expect((await call('GET', `/activities/${q.id}/stats`, { headers: await bearer(s1) })).status).toBe(200);
  });
});

describe('exam statistics and results (T-EXAM-06, S-EXAM-02)', () => {
  it('stats from settled data; students see scores and explanations only after reveal; exam_scores export', async () => {
    const lc = await liveCourse(4);
    const [s1 = lc.teacher, s2 = lc.teacher, s3 = lc.teacher] = lc.students;
    const explanation = await uploadFile(
      lc,
      lc.teacher,
      'explanation',
      new Uint8Array([0x25, 0x50, 0x44, 0x46, 0x2d]),
      'application/pdf',
      'ans.pdf',
    );
    const q = await createExam(lc, {}, [{ ...ITEMS[0], explanation_file_id: explanation }, ITEMS[1], ITEMS[2]]);
    expect(await errCode(await call('GET', `/activities/${q.id}/exam-stats`, { headers: lc.staffHeaders }))).toBe('live.errNotClosed');
    await playQuestion(lc, q as unknown as Question);
    expect(await errCode(await call('GET', `/activities/${q.id}/exam-stats`, { headers: lc.staffHeaders }))).toBe('live.errStillOpen');
    await handIn(s1, q, [
      { item_id: itemId(q, 0), answer: { options: [optId(q, 0, 'Taipei')] } },
      { item_id: itemId(q, 1), answer: { options: [optId(q, 1, '2'), optId(q, 1, '4')] } },
    ]);
    await handIn(s2, q, [{ item_id: itemId(q, 0), answer: { options: [optId(q, 0, 'Taipei')] } }]);
    await handIn(s3, q, [{ item_id: itemId(q, 2), answer: { text: 'x' } }]);
    // Before settle, my-response has the paper state but no score.
    const mineLive = await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s1) })
    ).json<{
      submission: Record<string, unknown>;
      results: Record<string, unknown>[];
    }>();
    expect(mineLive.submission).toMatchObject({ status: 'submitted' });
    expect(mineLive.results[0]).not.toHaveProperty('score');
    await settle(lc, q);
    const r3 = await responseOf(q.id, s3.id, itemId(q, 2));
    await call('PATCH', `/responses/${r3?.id}/grade`, { body: { score: 2, rev: 0 }, headers: lc.staffHeaders });

    const statsRes = await call('GET', `/activities/${q.id}/exam-stats`, { headers: lc.staffHeaders });
    expect(statsRes.status).toBe(200);
    expect(statsRes.headers.get('X-Edge-Cache')).toBe('miss');
    const stats = await statsRes.json<{
      items: Record<string, unknown>[];
      students: Record<string, unknown>[];
      distribution: { count: number }[];
    }>();
    // Totals: s1 6.5, s2 2.5, s3 2 (graded); s4 never opened.
    expect(stats).toMatchObject({
      total_points: 10,
      roster_count: 4,
      submitted_count: 3,
      graded_count: 3,
      not_submitted_count: 1,
      average: 3.67,
      median: 2.5,
      max: 6.5,
      min: 2,
    });
    expect(stats.distribution).toHaveLength(10);
    expect(stats.distribution.reduce((s, b) => s + b.count, 0)).toBe(3);
    expect(stats.items[0]).toMatchObject({ points: 2.5, answered_count: 2, correct_count: 2, correct_rate: 0.67, average_score: 2.5 });
    expect(stats.items[2]).toMatchObject({ answered_count: 1, graded_count: 1, ungraded_count: 0, correct_count: null, average_score: 2 });
    expect(stats.students.find((s) => s.user_id === s1.id)).toMatchObject({ status: 'graded', total_score: 6.5 });
    expect(stats.students.find((s) => s.user_id === lc.students[3]?.id)).toMatchObject({ status: null, total_score: null });
    // Cached per stats_rev; a grade bumps it.
    expect((await call('GET', `/activities/${q.id}/exam-stats`, { headers: lc.staffHeaders })).headers.get('X-Edge-Cache')).toBe('hit');
    expect(await errCode(await call('GET', `/activities/${q.id}/exam-stats`, { headers: await bearer(s1) }))).toBe('common.errForbidden');

    // S-EXAM-02: nothing before reveal …
    const hidden = await (
      await call('GET', `/activities/${q.id}`, { headers: await bearer(s1) })
    ).json<Exam & { my_submission: Record<string, unknown> }>();
    expect(hidden.items.find((i) => i.id === itemId(q, 0))?.explanation_file_id).toBeNull();
    expect(hidden.my_submission).not.toHaveProperty('total_score');
    // … then scores, key and explanation after reveal.
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    const shown = await (
      await call('GET', `/activities/${q.id}`, { headers: await bearer(s1) })
    ).json<Exam & { my_submission: Record<string, unknown> }>();
    expect(shown.items.find((i) => i.id === itemId(q, 0))?.explanation_file_id).toBe(explanation);
    expect(shown.my_submission).toMatchObject({ status: 'graded', auto_score: 6.5, total_score: 6.5 });
    expect((await call('POST', `/uploads/${explanation}/download-url`, { headers: await bearer(s1) })).status).toBe(200);
    const mine = await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s3) })
    ).json<{
      submission: Record<string, unknown>;
      results: Record<string, unknown>[];
    }>();
    expect(mine.submission).toMatchObject({ status: 'graded', manual_score: 2, total_score: 2 });
    expect(mine.results[0]).toMatchObject({ score: 2 });

    // exam_scores export (SDD §15): header + one row per active student.
    const job = await (
      await call('POST', `/courses/${lc.cid}/exports`, {
        body: { kind: 'exam_scores', params: { activity_id: q.id } },
        headers: lc.staffHeaders,
        env: testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue }),
      })
    ).json<{ id: string; kind: string }>();
    expect(job.kind).toBe('exam_scores');
    expect(await processExport(env, job.id, 1)).toBe('done');
    const done = await d1
      .prepare(`SELECT row_count, r2_key FROM export_jobs WHERE id = ?`)
      .bind(job.id)
      .first<{ row_count: number; r2_key: string }>();
    expect(done?.row_count).toBe(5);
    const csv = (await (await env.UNICOU_R2_EXPORTS.get(done?.r2_key ?? ''))?.text()) ?? '';
    expect(csv).toContain('總分（滿分 10）');
    expect(csv).toContain('6.5');
    const notExam = await call('POST', `/courses/${lc.cid}/exports`, {
      body: { kind: 'exam_scores' },
      headers: lc.staffHeaders,
    });
    expect(await notExam.json()).toMatchObject({ error: { fields: { 'params.activity_id': 'exports.validation.activityRequired' } } });
  });
});
