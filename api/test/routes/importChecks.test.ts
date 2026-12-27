/**
 * P2-23 (SDD §22.56.3): the check of brought-in questions — duplicates (in the file and against the course),
 * contradictory keys and copy-and-paste leftovers. Advice only: the import still goes through.
 */
import { describe, expect, it } from 'vitest';
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { app } from '../../src/app';
import { checkImport, normalizeText, questionChecks, type CheckedQuestion } from '../../src/services/activities/importChecks';
import { API, testEnv } from '../helpers/app';
import { bearer, createCourse, createUser } from '../helpers/fixtures';

async function setup() {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher);
  return { cid, headers: await bearer(teacher) };
}

async function post(path: string, headers: Record<string, string>, csv: string) {
  const ctx = createExecutionContext();
  const res = await app.request(
    `${API}/api/v1${path}`,
    { method: 'POST', headers: { ...headers, 'Content-Type': 'text/csv' }, body: csv },
    testEnv(),
    ctx,
  );
  await waitOnExecutionContext(ctx);
  return res;
}

interface Preview {
  error_count: number;
  rows: { row: number; checks: { code: string; detail?: string }[] }[];
}

const q = (prompt: string, labels: string[], correct: number[] = [0], type = 'single'): CheckedQuestion => ({
  row: 1,
  type,
  prompt,
  options: labels.map((label, i) => ({ label, is_correct: correct.includes(i) })),
  allow_other: false,
});
const codes = (x: CheckedQuestion) => questionChecks(x).map((c) => c.code);

const HEAD = '題型,題目,選項1,選項2,選項3,正解';

describe('import check (P2-23)', () => {
  it('flags answers that contradict themselves or give themselves away', () => {
    expect(codes(q('最高的山？', ['玉山', '雪山'], []))).toEqual(['noKey']);
    expect(codes({ ...q('你怎麼來？', ['公車', '捷運'], []), allow_other: true })).toEqual([]);
    expect(codes(q('質數？', ['2', '3'], [0, 1], 'multi'))).toEqual(['allCorrect']);
    expect(questionChecks(q('哪個？', ['鈉', '鉀', '鈉'], [0]))).toEqual([{ code: 'conflictingOptions', detail: 'A, C' }]);
    expect(codes(q('最高的山？答案：A', ['玉山', '雪山']))).toEqual(['answerInText']);
    expect(codes(q('Pick one', ['Yushan (correct)', 'Xueshan']))).toEqual(['answerInText']);
    expect(codes(q('最高的山？', ['A. 玉山', 'B. 雪山']))).toEqual(['optionPrefix']);
    expect(codes(q('最高的山？', ['(1)玉山', '(2)雪山']))).toEqual(['optionPrefix']);
    expect(codes(q('**最高**的山？', ['玉山', '雪山']))).toEqual(['markdown']);
  });

  it('leaves ordinary questions alone', () => {
    expect(codes(q('請寫出你的答案：', [], [], 'text'))).toEqual([]);
    expect(codes(q('圓周率約為？', ['3.14', '2.71']))).toEqual([]);
    expect(codes(q('版本？', ['1.5', '2.5']))).toEqual([]);
    expect(codes(q('Which is cobalt?', ['Co', 'CO']))).toEqual([]);
    expect(codes(q('哪個是正確的？', ['以上皆正確', '（不正確）的敘述']))).toEqual([]);
  });

  it('treats width, spacing and closing punctuation as the same question, not case or symbols', () => {
    expect(normalizeText('台灣 最高的山？')).toBe(normalizeText('台灣最高的山?'));
    expect(normalizeText('Ｗhat is it.')).toBe('What is it');
    expect(normalizeText('x²')).not.toBe(normalizeText('x2'));
    expect(normalizeText('CO')).not.toBe(normalizeText('Co'));
  });

  it('finds duplicates in the file and in the course, and still imports', async () => {
    const { cid, headers } = await setup();
    const first = [HEAD, 'single,台灣最高的山？,玉山,雪山,,1'].join('\n');
    expect((await post(`/courses/${cid}/question-imports`, headers, first)).status).toBe(201);

    const csv = [
      HEAD,
      'single,台灣最高的山？,雪山,玉山,,2', // the same question, options swapped
      'single,台灣 最高的山?,玉山,雪山,,2', // same options, another key
      'single,最長的河？,濁水溪,淡水河,,1',
      'single,最長的河？,濁水溪,淡水河,,1',
      'single,最長的河？,高屏溪,大甲溪,,1', // other options: another question
    ].join('\n');
    const res = await post(`/courses/${cid}/question-imports/preview`, headers, csv);
    const p = await res.json<Preview>();
    expect(p.error_count).toBe(0);
    expect(p.rows.map((r) => r.checks)).toEqual([
      [{ code: 'duplicateInBank', detail: '台灣最高的山？' }],
      [
        { code: 'duplicateInFileKeyDiffers', detail: '2' },
        { code: 'duplicateInBankKeyDiffers', detail: '台灣最高的山？' },
      ],
      [],
      [{ code: 'duplicateInFile', detail: '4' }],
      [],
    ]);
    // advice only
    expect((await post(`/courses/${cid}/question-imports`, headers, csv)).status).toBe(201);
    // another course does not see these questions
    const other = await setup();
    const clean = await (await post(`/courses/${other.cid}/question-imports/preview`, other.headers, first)).json<Preview>();
    expect(clean.rows[0]?.checks).toEqual([]);
  });
});

describe('import check on hostile text', () => {
  it('trims closing punctuation in linear time', () => {
    expect(normalizeText('a. .')).toBe('a.');
    expect(normalizeText('好嗎。.?:')).toBe('好嗎');
    const t0 = performance.now();
    expect(normalizeText(`${'.'.repeat(200_000)}x`)).toHaveLength(200_001);
    expect(performance.now() - t0).toBeLessThan(1000);
  });

  it('checks no row that already has errors', () => {
    const bad = { ...q('哪個？', ['鈉', '鉀'], []), errors: [{ field: 'x' }] };
    const good = { ...q('哪個？', ['鈉', '鉀']), row: 2 };
    expect(checkImport([bad, good], [])).toEqual(
      new Map([
        [1, []],
        [2, []],
      ]),
    );
  });
});
