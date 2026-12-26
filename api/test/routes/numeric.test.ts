import { d1 } from '../pg';
/**
 * P1-6 parametric numeric questions (SDD §22.53.3): every respondent gets their own values, the formula and ranges
 * never reach a student, the server marks, and the values stored with an answer reproduce its mark.
 */
import { describe, expect, it } from 'vitest';
import {
  drawValues,
  expectedAnswer,
  fillPrompt,
  isWithin,
  itemSeed,
  parseFormula,
  valueSeed,
  type NumericSpec,
} from '../../src/durable-objects/live/policies/numeric';
import { markSpecAnswer } from '../../src/durable-objects/live/policies/questionTypes';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  answer,
  connect,
  createQuestion,
  drainAlarms,
  hello,
  liveCourse,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';

const SPEC: NumericSpec = {
  variables: [
    { name: 'm', min: 1, max: 1000, step: 1, decimals: 0 },
    { name: 'a', min: 0.5, max: 9.5, step: 0.5, decimals: 1 },
  ],
  formula: 'm * a + 7777',
  tolerance: { mode: 'abs', value: 0.01 },
};
const PROMPT = 'Mass {{m}} kg, acceleration {{ a }}. Force?';
const knows = { 'X-UniCou-Item-Types': 'hotspot,numeric' };

type Item = { id: string; type: string; prompt: string; numeric?: NumericSpec; expected?: number; pending_values?: boolean };
type Activity = Question & { run_no: number; items: Item[] };

const numericQuestion = async (lc: LiveCourse, over: Record<string, unknown> = {}) =>
  (await createQuestion(lc, over, { type: 'numeric', prompt: PROMPT, options: [], numeric: SPEC })) as Activity;
const get = async (aid: string, u: TestUser) => call('GET', `/activities/${aid}`, { headers: { ...(await bearer(u)), ...knows } });
const send = (s: TestUser, q: Question, a: unknown) => answer(s, q, a as { text: string });
const valuesOf = (q: Activity, s: TestUser, runNo = 1) =>
  drawValues(SPEC, itemSeed(valueSeed(q.id, runNo, `u:${s.id}`), q.items[0]?.id ?? ''));
const rightAnswer = (q: Activity, s: TestUser) => expectedAnswer(SPEC, valuesOf(q, s)) ?? Number.NaN;

async function settle(lc: LiveCourse, q: { id: string }) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
}

const fieldsOf = async (lc: LiveCourse, item: Record<string, unknown>, over: Record<string, unknown> = {}) =>
  (
    await (
      await call('POST', `/courses/${lc.cid}/activities`, {
        body: { title: 't', items: [{ type: 'numeric', prompt: 'x = {{x}}', ...item }], ...over },
        headers: lc.staffHeaders,
      })
    ).json<{ error?: { fields?: Record<string, string> } }>()
  ).error?.fields;

describe('formula (pure)', () => {
  const run = (f: string, v: Record<string, number> = {}) => parseFormula(f, new Set(Object.keys(v)))?.(v) ?? null;

  it('follows the usual precedence', () => {
    expect(run('1 + 2 * 3')).toBe(7);
    expect(run('(1 + 2) * 3')).toBe(9);
    expect(run('-2 ^ 2')).toBe(-4);
    expect(run('2 ^ 3 ^ 2')).toBe(512);
    expect(run('2 ^ -1')).toBe(0.5);
    expect(run('10 / 4 - 1')).toBe(1.5);
    expect(run('sqrt(x*x + y*y)', { x: 3, y: 4 })).toBe(5);
    expect(run('max(abs(-2), log(1000)) + cos(pi) + ln(e)')).toBe(3);
    expect(run('1.5e2 + .5')).toBe(150.5);
  });

  it('accepts nothing but arithmetic', () => {
    for (const bad of [
      '',
      '1 +',
      '(1',
      '1 2',
      'x',
      'constructor(1)',
      'globalThis',
      'a.b',
      '1; 2',
      'sqrt 4',
      'sqrt(1, 2)',
      '__proto__',
      `${'('.repeat(80)}1${')'.repeat(80)}`,
      `${'-'.repeat(80)}1`,
    ])
      expect(run(bad), bad).toBeNull();
  });

  it('gives the same values for the same seed, within range and on the step', () => {
    expect(drawValues(SPEC, 'abc')).toEqual(drawValues(SPEC, 'abc'));
    const sets = Array.from({ length: 200 }, (_, i) => drawValues(SPEC, `s${i}`));
    for (const v of sets) {
      expect(v.m).toBeGreaterThanOrEqual(1);
      expect(v.m).toBeLessThanOrEqual(1000);
      expect(Number.isInteger(v.m)).toBe(true);
      expect(Number.isInteger((v.a ?? 0) * 2)).toBe(true);
    }
    expect(new Set(sets.map((v) => v.m)).size).toBeGreaterThan(150);
    expect(fillPrompt(PROMPT, SPEC, { m: 3, a: 2 })).toBe('Mass 3 kg, acceleration 2.0. Force?');
  });

  it('judges the tolerance, absolute or relative', () => {
    expect(isWithin(10.05, 10, { mode: 'abs', value: 0.05 })).toBe(true);
    expect(isWithin(10.06, 10, { mode: 'abs', value: 0.05 })).toBe(false);
    expect(isWithin(-101, -100, { mode: 'rel', value: 0.01 })).toBe(true);
    expect(isWithin(-102, -100, { mode: 'rel', value: 0.01 })).toBe(false);
    // 1 % of nothing is nothing.
    expect(isWithin(0, 0, { mode: 'rel', value: 0.01 })).toBe(true);
    expect(isWithin(0.001, 0, { mode: 'rel', value: 0.01 })).toBe(false);
    expect(isWithin(0.3, expectedAnswer({ ...SPEC, variables: [], formula: '0.1 + 0.2' }, {}) ?? 0, { mode: 'abs', value: 0 })).toBe(true);
  });
});

describe('how close counts as right (pure)', () => {
  const EXACT = { mode: 'abs', value: 0 } as const;
  const expected = (formula: string) => expectedAnswer({ ...SPEC, variables: [], formula }, {}) ?? Number.NaN;
  /** Whether `answer` to `formula` is right. */
  const right = (formula: string, answer: number, tolerance: Parameters<typeof isWithin>[2] = EXACT) =>
    isWithin(answer, expected(formula), tolerance);

  it('a very small answer is told from 0 and from its neighbours', () => {
    expect(expected('3 * 1.6e-19')).toBe(4.8e-19);
    expect(right('3 * 1.6e-19', 4.8e-19)).toBe(true);
    for (const wrong of [0, 1e-10, -4.8e-19, 4.81e-19, 4.8e-18]) expect(right('3 * 1.6e-19', wrong)).toBe(false);
    expect(right('3 * 1.6e-19', 4.85e-19, { mode: 'rel', value: 0.02 })).toBe(true);
    expect(right('3 * 1.6e-19', 0, { mode: 'rel', value: 0.02 })).toBe(false);
  });

  it('a very large whole answer is exact', () => {
    expect(right('10 ^ 12', 1e12)).toBe(true);
    for (const wrong of [1e12 + 1, 1e12 - 1, 1e12 + 1000]) expect(right('10 ^ 12', wrong)).toBe(false);
    // More than 12 digits: not rounded.
    expect(expected('123456789012345')).toBe(123456789012345);
    expect(right('123456789012345', 123456789012345)).toBe(true);
    expect(right('123456789012345', 123456789012000)).toBe(false);
    expect(right('6.02214076e23 * 2', 1.204428152e24)).toBe(true);
    expect(right('6.02214076e23 * 2', 1.2045e24)).toBe(false);
  });

  it('what is left of a difference that should be 0 is 0', () => {
    for (const f of [
      '0.1 + 0.2 - 0.3',
      '0.3 - (0.1 + 0.2)',
      '-0.3 + 0.1 + 0.2',
      '3 * 0.1 - 0.3',
      '(0.1 + 0.2 - 0.3) * 10 ^ 20',
      '-(0.5 - 0.5)',
    ])
      expect(Object.is(expected(f), 0), f).toBe(true);
    for (const f of [
      'sin(pi)',
      'sin(-pi)',
      'sin(100 * pi)',
      'cos(pi / 2)',
      'cos(3 * pi / 2)',
      'tan(pi)',
      'ln(0.1 * 3 / 0.3)',
      'acos(0.3 / (0.1 * 3))',
    ])
      expect(Object.is(expected(f), 0), f).toBe(true);
    expect(right('0.1 + 0.2 - 0.3', 0)).toBe(true);
    expect(expected('1 / 0 + 1')).toBeNaN();
    for (const wrong of [1e-9, -1e-9, 1e-15]) expect(right('0.1 + 0.2 - 0.3', wrong)).toBe(false);
    // Small, but no remainder of anything.
    expect(expected('sin(1e-15)')).toBe(1e-15);
    expect(expected('tan(1e-15) + 0')).toBe(1e-15);
    expect(expected('1.6e-19 - 1.5e-19')).toBe(1e-20);
    expect(expected('sin(10 ^ 12)')).toBeCloseTo(Math.sin(1e12), 9);
    expect(expected('sin(3.14)')).toBeCloseTo(0.00159265, 8);
    expect(expected('ln(1.000001)')).toBeCloseTo(9.999995e-7, 12);
    expect(expected('ln(10 ^ 15)')).toBeCloseTo(34.5387763949, 9);
    expect(expected('acos(0.99999)')).toBeCloseTo(0.00447214, 7);
  });

  it('negative answers and repeating decimals', () => {
    expect(right('-7.5 * 2', -15)).toBe(true);
    expect(right('-7.5 * 2', 15)).toBe(false);
    expect(right('1 / 3', 0.333333333)).toBe(true);
    expect(right('-1 / 3', -0.333333333)).toBe(true);
    expect(right('1 / 3', 0.33333333)).toBe(false);
    expect(right('2 / 3', 0.666666667)).toBe(true);
    expect(right('100 / 3', 33.333333333)).toBe(true);
    expect(right('100 / 3', 33.33)).toBe(false);
    expect(right('100 / 3', 33.33, { mode: 'abs', value: 0.01 })).toBe(true);
  });

  it('decimals written out as far as people do are right, whatever the size', () => {
    for (const [f, ...answers] of [
      ['1 / 7', 0.142857143],
      ['1 / 6', 0.166666667],
      ['1 / 14', 0.071428571],
      ['1 / 700', 0.001428571],
      ['1000 / 3', 333.333333333, 333.3333333],
      ['10000 / 7', 1428.571429],
      ['10 ^ 12 / 3', 333333333333.33, 333333333333.3333],
      ['123456789 + 0.0001', 123456789.0001],
      ['1234567890123 + 0.1', 1234567890123.1],
    ] as const)
      for (const a of answers) expect(right(f, a), `${f} = ${a}`).toBe(true);
    expect(right('1 / 7', 0.1428571)).toBe(false);
    expect(right('10000 / 7', 1428.57)).toBe(false);
    expect(right('10 ^ 12 / 3', 333333330000)).toBe(false);
  });

  it('whole numbers are subtracted as they are, and a sum forgets the rounding of all its parts', () => {
    expect(expected('1000000000001 - 1000000000000')).toBe(1);
    expect(right('1000000000001 - 1000000000000', 0)).toBe(false);
    expect(expected('9007199254740991 - 9007199254740990')).toBe(1);
    expect(expected('1000000000000.5 - 1000000000000')).toBe(0.5);
    expect(expected('1000000 + 0.1 - 1000000 - 0.1')).toBe(0);
    expect(expected('10 ^ 12 * (0.1 + 0.2)')).toBe(3e11);
    expect(expected('1.1 * 1.1 * 1.1 - 1.331')).toBe(0);
  });

  it('the ends of the allowance are inside it', () => {
    const abs = (value: number) => ({ mode: 'abs', value }) as const;
    const rel = (value: number) => ({ mode: 'rel', value }) as const;
    for (const [e, value, low, high] of [
      [0.3, 0.1, 0.2, 0.4],
      [0, 0.1, -0.1, 0.1],
      [5, 0.05, 4.95, 5.05],
      [-0.3, 0.1, -0.4, -0.2],
      [1e9, 0.1, 999999999.9, 1000000000.1],
      [1e-6, 100, -99.999999, 100.000001],
      [4.8e-19, 1e-20, 4.7e-19, 4.9e-19],
    ] as const) {
      expect(isWithin(low, e, abs(value)), `${e} - ${value}`).toBe(true);
      expect(isWithin(high, e, abs(value)), `${e} + ${value}`).toBe(true);
      expect(isWithin(low - value / 100, e, abs(value)), `below ${low}`).toBe(false);
      expect(isWithin(high + value / 100, e, abs(value)), `above ${high}`).toBe(false);
    }
    for (const [e, value, low, high] of [
      [100, 0.07, 93, 107],
      [0.3, 0.1, 0.27, 0.33],
      [1e12, 0.29, 7.1e11, 1.29e12],
      [-4.8e-19, 0.5, -7.2e-19, -2.4e-19],
    ] as const) {
      expect(isWithin(low, e, rel(value)), `${e} - ${value}`).toBe(true);
      expect(isWithin(high, e, rel(value)), `${e} + ${value}`).toBe(true);
      expect(isWithin(high + Math.abs(e) * 0.001, e, rel(value)), `above ${high}`).toBe(false);
    }
  });
});

describe('the editor', () => {
  it('checks the definition', async () => {
    const lc = await liveCourse(0);
    const x = { name: 'x', min: 0, max: 5, step: 1, decimals: 0 };
    const ok = { variables: [x], formula: 'x + 1', tolerance: { mode: 'abs', value: 0 } };
    const field = async (numeric: unknown) => Object.values((await fieldsOf(lc, { numeric })) ?? {});
    expect(await field({ ...ok, formula: 'x +' })).toContain('activities.validation.numericFormula');
    expect(await field({ ...ok, formula: 'y' })).toContain('activities.validation.numericFormula');
    expect(await field({ ...ok, formula: '1 / x' })).toContain('activities.validation.numericNotFinite');
    // Few enough combinations are all tried: one bad value in the middle is found.
    expect(await field({ ...ok, variables: [{ ...x, max: 4000 }], formula: '1 / (x - 1234)' })).toContain(
      'activities.validation.numericNotFinite',
    );
    expect(await field({ ...ok, variables: [{ ...x, max: -1 }] })).toContain('activities.validation.numericVariable');
    expect(await field({ ...ok, variables: [{ ...x, name: 'pi' }] })).toContain('activities.validation.numericVariable');
    expect(await field({ ...ok, variables: [x, x] })).toContain('activities.validation.numericVariable');
    expect(await field({ ...ok, tolerance: { mode: 'abs', value: -1 } })).toContain('activities.validation.numericTolerance');
    expect(Object.values((await fieldsOf(lc, { prompt: '{{y}}', numeric: ok })) ?? {})).toContain(
      'activities.validation.numericPlaceholder',
    );
    expect(Object.values((await fieldsOf(lc, {})) ?? {})).toContain('activities.validation.numericRequired');
    expect(Object.values((await fieldsOf(lc, { numeric: ok }, { anonymous: true })) ?? {})).toContain(
      'activities.validation.numericNotAnonymous',
    );
  });

  it('previews three versions with their answers, for staff', async () => {
    const lc = await liveCourse(1);
    const body = { prompt: PROMPT, numeric: SPEC };
    const res = await call('POST', `/courses/${lc.cid}/numeric-preview`, { body, headers: lc.staffHeaders });
    expect(res.status).toBe(200);
    const { samples } = await res.json<{ samples: { values: Record<string, number>; prompt: string; answer: number }[] }>();
    expect(samples).toHaveLength(3);
    for (const s of samples) {
      expect(s.prompt).toBe(fillPrompt(PROMPT, SPEC, s.values));
      expect(s.answer).toBe(expectedAnswer(SPEC, s.values));
    }
    const student = lc.students[0] ?? lc.teacher;
    expect((await call('POST', `/courses/${lc.cid}/numeric-preview`, { body, headers: await bearer(student) })).status).toBe(403);
  });

  it('is copied with the question', async () => {
    const lc = await liveCourse(0);
    const q = await numericQuestion(lc);
    const dup = await (await call('POST', `/activities/${q.id}/duplicate`, { headers: lc.staffHeaders })).json<Activity>();
    expect(dup.items[0]).toMatchObject({ type: 'numeric', prompt: PROMPT, numeric: SPEC });
  });
});

describe('live', () => {
  it('gives each student their own numbers, never the formula, and marks against theirs', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await numericQuestion(lc);
    const { socket } = await connect(lc, s2);
    await hello(socket);
    await playQuestion(lc, q);

    const text1 = await (await get(q.id, s1)).text();
    const text2 = await (await get(q.id, s2)).text();
    for (const t of [text1, text2]) {
      expect(t).not.toContain('formula');
      expect(t).not.toContain('7777');
      expect(t).not.toContain('variables');
      expect(t).not.toContain('"expected"');
      expect(t).not.toContain('{{');
    }
    const item1 = (JSON.parse(text1) as Activity).items[0];
    expect(item1?.prompt).toBe(fillPrompt(PROMPT, SPEC, valuesOf(q, s1)));
    expect((JSON.parse(text2) as Activity).items[0]?.prompt).not.toBe(item1?.prompt);
    // Each student's copy of the push carries their own numbers too (the event and the snapshot), so a class opening
    // the question reads nothing over REST; never the formula, the ranges or the key.
    const opened = await socket?.next('activity.opened');
    const pushed = JSON.stringify(opened?.data);
    expect((opened?.data.items as Item[] | undefined)?.[0]?.prompt).toBe(fillPrompt(PROMPT, SPEC, valuesOf(q, s2)));
    const snapshot = await (await call('GET', `/courses/${lc.cid}/live`, { headers: await bearer(s1) })).text();
    expect(snapshot).toContain(JSON.stringify(item1?.prompt));
    for (const t of [pushed, snapshot]) {
      expect(t).not.toContain('pending_values');
      expect(t).not.toContain('formula');
      expect(t).not.toContain('7777');
      expect(t).not.toContain('"expected"');
      expect(t).not.toContain('{{');
    }
    socket?.ws.close(1000);

    expect(await errCode(await send(s1, q, { text: '12' }))).toBe('exam.errAppUpdateRequired');
    expect(await errCode(await send(s1, q, { options: [crypto.randomUUID()] }))).toBe('live.errInvalidAnswer');
    // A student cannot choose the values they are marked against.
    expect((await send(s1, q, { number: 1, vars: { m: 1, a: 1 } })).status).toBe(400);
    expect((await send(s1, q, { number: rightAnswer(q, s1) })).status).toBe(200);
    // Somebody else's right answer is wrong.
    expect((await send(s2, q, { number: rightAnswer(q, s1) })).status).toBe(200);
    await settle(lc, q);

    const closed = await (await get(q.id, s1)).text();
    expect(closed).not.toContain('"expected"');
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    await d1.prepare(`UPDATE activities SET revealed = 1 WHERE id = ?`).bind(q.id).run();
    const revealed = await (await get(q.id, s1)).text();
    expect(revealed).not.toContain('formula');
    expect((JSON.parse(revealed) as Activity).items[0]?.expected).toBe(rightAnswer(q, s1));

    const { results } = await d1
      .prepare(`SELECT user_id, is_correct, answer_json FROM responses WHERE activity_id = ?`)
      .bind(q.id)
      .all<{ user_id: string; is_correct: number; answer_json: string }>();
    expect(Object.fromEntries(results.map((r) => [r.user_id, r.is_correct]))).toEqual({ [s1.id]: 1, [s2.id]: 0 });
    // What is stored reproduces the mark.
    for (const r of results) {
      const stored = JSON.parse(r.answer_json) as { number: number; vars: Record<string, number> };
      const who = lc.students.find((s) => s.id === r.user_id) ?? lc.teacher;
      expect(stored.vars).toEqual(valuesOf(q, who));
      expect(markSpecAnswer({ type: 'numeric', numeric: SPEC }, r.answer_json)).toBe(r.is_correct === 1);
    }
  });
});

describe('group answering', () => {
  it('gives a group one set of numbers and marks the group against it', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const made = await call('POST', `/courses/${lc.cid}/groups`, { body: { user_ids: [s1.id, s2.id] }, headers: lc.staffHeaders });
    const { id: groupId } = await made.json<{ id: string }>();
    const q = await numericQuestion(lc, { answer_mode: 'group' });
    await playQuestion(lc, q);
    const prompt = async (s: TestUser) => (await (await get(q.id, s)).json<Activity>()).items[0]?.prompt;
    const values = drawValues(SPEC, itemSeed(valueSeed(q.id, 1, `g:${groupId}`), q.items[0]?.id ?? ''));
    expect(await prompt(s1)).toBe(fillPrompt(PROMPT, SPEC, values));
    expect(await prompt(s2)).toBe(await prompt(s1));
    // The live copy of each member carries the group's numbers as well.
    const live = await (await call('GET', `/courses/${lc.cid}/live`, { headers: await bearer(s2) })).text();
    expect(live).toContain(JSON.stringify(fillPrompt(PROMPT, SPEC, values)));
    expect((await send(s2, q, { number: expectedAnswer(SPEC, values) })).status).toBe(200);
    await settle(lc, q);
    const row = await d1.prepare(`SELECT is_correct FROM responses WHERE activity_id = ?`).bind(q.id).first();
    expect(row).toEqual({ is_correct: 1 });
  });
});

describe('exam', () => {
  it('is on each paper with its own numbers, scored by the server, and readable in my data', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const res = await call('POST', `/courses/${lc.cid}/activities`, {
      headers: lc.staffHeaders,
      body: { kind: 'exam', title: 'Physics', items: [{ type: 'numeric', prompt: PROMPT, points: 4, numeric: SPEC }] },
    });
    expect(res.status).toBe(201);
    const q = await res.json<Activity>();
    await playQuestion(lc, q);

    const old = await call('GET', `/activities/${q.id}`, { headers: await bearer(s1) });
    expect(await errCode(old)).toBe('exam.errAppUpdateRequired');
    const paper = await (await get(q.id, s1)).json<Activity>();
    expect(paper.items[0]?.prompt).toBe(fillPrompt(PROMPT, SPEC, valuesOf(q, s1)));

    const handIn = async (s: TestUser, number: number) =>
      call('POST', `/activities/${q.id}/submission`, {
        body: { answers: [{ item_id: q.items[0]?.id, answer: { number } }] },
        headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
      });
    expect((await handIn(s1, rightAnswer(q, s1))).status).toBe(200);
    expect((await handIn(s2, rightAnswer(q, s2) + 1)).status).toBe(200);
    await settle(lc, q);

    const { results } = await d1
      .prepare(`SELECT user_id, status, total_score FROM submissions WHERE activity_id = ?`)
      .bind(q.id)
      .all<{ user_id: string; status: string; total_score: number }>();
    expect(Object.fromEntries(results.map((r) => [r.user_id, [r.status, r.total_score]]))).toEqual({
      [s1.id]: ['graded', 4],
      [s2.id]: ['graded', 0],
    });
    const mine = await (await call('POST', '/me/data-export', { headers: await bearer(s1) })).text();
    expect(mine).not.toContain('formula');
    expect(mine).not.toContain('7777');
  });
});
