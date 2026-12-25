import { d1 } from '../pg';
/**
 * T-EXAM-07 (SDD §22.31): exam text items with a key are scored automatically — character-exact, case-blind,
 * ends trimmed, inner whitespace exact, several accepted answers one per line. Manual override keeps priority;
 * clearing it restores the automatic score; changing the key after the exam rescores the current run's
 * automatic scores only. Grading list, exam stats, export and the student's revealed result agree.
 */
import { describe, expect, it } from 'vitest';
import { matchTextKey, normalizeTextKey } from '../../src/durable-objects/live/policies/exam';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { drainAlarms, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';

interface Item {
  id: string;
  type: string;
  correct_text?: string | null;
}
interface Exam {
  id: string;
  rev: number;
  run_no: number;
  items: Item[];
}

const KEYED = [
  { type: 'text', prompt: 'Capital of Taiwan?', points: 4, correct_text: '  Taipei \n\n台北\n' },
  { type: 'text', prompt: 'Explain.', points: 6 },
];

async function createExam(lc: LiveCourse, items: unknown[] = KEYED, over: Record<string, unknown> = {}): Promise<Exam> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Quiz', items, ...over },
    headers: lc.staffHeaders,
  });
  if (res.status !== 201) throw new Error(`createExam ${res.status} ${await res.text()}`);
  return res.json();
}

const handIn = async (s: TestUser, q: Exam, text: string) =>
  call('POST', `/activities/${q.id}/submission`, {
    body: { answers: [{ item_id: q.items[0]?.id, answer: { text } }] },
    headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
  });

async function settle(lc: LiveCourse, q: { id: string }) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
}

const resp = (aid: string, uid: string, item: string) =>
  d1
    .prepare(`SELECT id, score, is_correct, graded_at, grade_rev FROM responses WHERE activity_id = ? AND user_id = ? AND item_id = ?`)
    .bind(aid, uid, item)
    .first<{ id: string; score: number | null; is_correct: number | null; graded_at: number | null; grade_rev: number }>();
const sub = (aid: string, uid: string) =>
  d1
    .prepare(`SELECT status, auto_score, manual_score, total_score FROM submissions WHERE activity_id = ? AND user_id = ?`)
    .bind(aid, uid)
    .first();
const statsRev = async (cid: string) =>
  (await d1.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(cid).first<{ stats_rev: number }>())?.stats_rev ?? 0;
const staffExam = async (lc: LiveCourse, id: string) => (await call('GET', `/activities/${id}`, { headers: lc.staffHeaders })).json<Exam>();
const putKey = (lc: LiveCourse, q: Exam, rev: number, key: string | null, h = lc.staffHeaders) =>
  call('PUT', `/activities/${q.id}/items/${q.items[0]?.id}/correct-text`, { body: { correct_text: key, rev }, headers: h });

describe('text key rule (pure)', () => {
  it('trims the ends, ignores case, keeps inner whitespace, accepts any line', () => {
    expect(normalizeTextKey('  a \n\n B\r\n')).toBe('a\nB');
    expect(normalizeTextKey(' \n ')).toBeNull();
    expect(matchTextKey('Taipei\n台北', ' TAIPEI ')).toBe(true);
    expect(matchTextKey('Taipei\n台北', '台北')).toBe(true);
    expect(matchTextKey('New York', 'new  york')).toBe(false); // extra spaces score zero
    expect(matchTextKey('New York', 'NewYork')).toBe(false);
    expect(matchTextKey('ＡＢＣ', 'abc')).toBe(false); // no width folding
    expect(matchTextKey('café', 'CAFÉ')).toBe(true); // NFC
    expect(matchTextKey(null, 'x')).toBeNull();
  });
});

describe('keys in the editor (T-EXAM-07)', () => {
  it('exam text items only; normalized; hidden from students until reveal; duplicated', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc);
    expect(q.items[0]?.correct_text).toBe('Taipei\n台北');
    expect(q.items[1]?.correct_text).toBeNull();
    const fields = async (body: Record<string, unknown>) =>
      (
        await (
          await call('POST', `/courses/${lc.cid}/activities`, { body, headers: lc.staffHeaders })
        ).json<{
          error: { fields?: Record<string, string> };
        }>()
      ).error.fields;
    expect(await fields({ kind: 'set', items: [{ type: 'text', prompt: 'x', correct_text: 'a' }] })).toMatchObject({
      'items.0.correct_text': 'exam.validation.keyExamOnly',
    });
    expect(
      await fields({
        kind: 'exam',
        items: [{ type: 'single', prompt: 'x', points: 1, correct_text: 'a', options: [{ label: 'a', is_correct: true }, { label: 'b' }] }],
      }),
    ).toMatchObject({ 'items.0.correct_text': 'exam.validation.keyTextOnly' });
    expect(
      await fields({ kind: 'exam', items: [{ type: 'text', require_image: true, prompt: 'x', points: 1, correct_text: 'a' }] }),
    ).toMatchObject({
      'items.0.correct_text': 'exam.validation.keyTextOnly',
    });
    const many = Array.from({ length: 21 }, (_, i) => `a${i}`).join('\n');
    expect(await fields({ kind: 'exam', items: [{ type: 'text', prompt: 'x', points: 1, correct_text: many }] })).toMatchObject({
      'items.0.correct_text': 'exam.validation.keyTooManyAnswers',
    });
    // A blank key is no key.
    const blank = await createExam(lc, [{ type: 'text', prompt: 'x', points: 1, correct_text: '  \n ' }]);
    expect(blank.items[0]?.correct_text).toBeNull();

    await playQuestion(lc, q as unknown as Question);
    const [s1 = lc.teacher] = lc.students;
    const student = await (await call('GET', `/activities/${q.id}`, { headers: await bearer(s1) })).json<Exam>();
    expect(student.items[0]?.correct_text).toBeNull();
    const dup = await (await call('POST', `/activities/${q.id}/duplicate`, { headers: lc.staffHeaders })).json<Exam>();
    expect(dup.items[0]?.correct_text).toBe('Taipei\n台北');
  });
});

describe('automatic scoring of keyed text (T-EXAM-07)', () => {
  it('scores at hand-in, settles graded, stats / grading list / student result agree; manual override wins', async () => {
    const lc = await liveCourse(4);
    const [s1 = lc.teacher, s2 = lc.teacher, s3 = lc.teacher, s4 = lc.teacher] = lc.students;
    const q = await createExam(lc, [KEYED[0]]);
    await playQuestion(lc, q as unknown as Question);
    expect((await handIn(s1, q, ' TAIPEI ')).status).toBe(200);
    await handIn(s2, q, '台  北'); // inner spaces differ → wrong
    await handIn(s3, q, '台北');
    await handIn(s4, q, 'Tainan');
    await settle(lc, q);
    const item = q.items[0]?.id ?? '';
    expect(await resp(q.id, s1.id, item)).toMatchObject({ score: 4, is_correct: 1, graded_at: null });
    expect(await resp(q.id, s2.id, item)).toMatchObject({ score: 0, is_correct: 0, graded_at: null });
    // No manual item left → graded; the key score is automatic.
    expect(await sub(q.id, s1.id)).toMatchObject({ status: 'graded', auto_score: 4, manual_score: null, total_score: 4 });
    expect(await sub(q.id, s2.id)).toMatchObject({ status: 'graded', auto_score: 0, total_score: 0 });

    const stats = await (
      await call('GET', `/activities/${q.id}/exam-stats`, { headers: lc.staffHeaders })
    ).json<{
      items: Record<string, unknown>[];
      average: number;
    }>();
    expect(stats.items[0]).toMatchObject({
      keyed: true,
      correct_count: 2,
      correct_rate: 0.5,
      graded_count: 4,
      ungraded_count: 0,
      manual_count: 0,
    });
    expect(stats.average).toBe(2);

    // Manual override: s2 gets 3 by hand; the paper's manual part carries it.
    const r2 = await resp(q.id, s2.id, item);
    const g = await call('PATCH', `/responses/${r2?.id}/grade`, { body: { score: 3, rev: r2?.grade_rev }, headers: lc.staffHeaders });
    expect(await g.json()).toMatchObject({
      score: 3,
      graded_by: lc.teacher.id,
      submission: { auto_score: 0, manual_score: 3, total_score: 3 },
    });
    // Full points by hand marks it correct.
    const r4 = await resp(q.id, s4.id, item);
    await call('PATCH', `/responses/${r4?.id}/grade`, { body: { score: 4, rev: r4?.grade_rev }, headers: lc.staffHeaders });
    expect(await resp(q.id, s4.id, item)).toMatchObject({ score: 4, is_correct: 1 });
    // Clearing a manual grade restores the automatic score (not "ungraded").
    const cleared = await call('PATCH', `/responses/${r4?.id}/grade`, {
      body: { score: null, rev: (r4?.grade_rev ?? 0) + 1 },
      headers: lc.staffHeaders,
    });
    expect(await cleared.json()).toMatchObject({
      score: 0,
      graded_by: null,
      graded_at: null,
      submission: { status: 'graded', total_score: 0 },
    });
    expect(await resp(q.id, s4.id, item)).toMatchObject({ is_correct: 0 });

    // The grading list tells automatic (graded_at null) from manual.
    const list = await (
      await call('GET', `/activities/${q.id}/responses?item=${item}`, { headers: lc.staffHeaders })
    ).json<{
      results: { user_id: string; score: number; graded_at: number | null }[];
    }>();
    expect(list.results.find((r) => r.user_id === s2.id)?.graded_at).not.toBeNull();
    expect(list.results.find((r) => r.user_id === s1.id)).toMatchObject({ score: 4, graded_at: null });

    // Revealed: the student sees the key, their mark and score.
    expect((await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders })).status).toBe(200);
    const view = await (await call('GET', `/activities/${q.id}`, { headers: await bearer(s1) })).json<Exam>();
    expect(view.items[0]?.correct_text).toBe('Taipei\n台北');
    const mine = await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s1) })
    ).json<{
      results: { is_correct: boolean; score: number }[];
      submission: { total_score: number };
    }>();
    expect(mine.results[0]).toMatchObject({ is_correct: true, score: 4 });
    expect(mine.submission.total_score).toBe(4);
  });

  it('changing the key after the exam rescores automatic scores only; refused while open; rev-locked', async () => {
    const lc = await liveCourse(4);
    const [s1 = lc.teacher, s2 = lc.teacher, s3 = lc.teacher, s4 = lc.teacher] = lc.students;
    const q = await createExam(lc, [{ type: 'text', prompt: 'Fill in', points: 2 }]);
    await playQuestion(lc, q as unknown as Question);
    // While open the key cannot change (the running paper's key lives in the DO).
    expect(await errCode(await putKey(lc, q, (await staffExam(lc, q.id)).rev, 'x'))).toBe('exam.errKeyWhileOpen');
    await handIn(s1, q, 'apple');
    await handIn(s2, q, 'Apple Pie');
    await handIn(s3, q, 'banana');
    await settle(lc, q);
    const item = q.items[0]?.id ?? '';
    // No key yet: hand grading as before; s3 graded by hand (0.5).
    expect(await sub(q.id, s1.id)).toMatchObject({ status: 'submitted', total_score: 0 });
    const r3 = await resp(q.id, s3.id, item);
    await call('PATCH', `/responses/${r3?.id}/grade`, { body: { score: 0.5, rev: 0 }, headers: lc.staffHeaders });

    const before = await statsRev(lc.cid);
    const rev = (await staffExam(lc, q.id)).rev;
    expect(await errCode(await putKey(lc, q, rev, 'apple', await bearer(s1)))).toBe('common.errForbidden');
    const res = await putKey(lc, q, rev, 'APPLE\nbanana');
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({
      regraded: 2,
      kept_manual: 1,
      activity: { rev: rev + 1, items: [{ correct_text: 'APPLE\nbanana' }] },
    });
    expect(await statsRev(lc.cid)).toBeGreaterThan(before);
    expect(await resp(q.id, s1.id, item)).toMatchObject({ score: 2, is_correct: 1, graded_at: null, grade_rev: 1 });
    expect(await resp(q.id, s2.id, item)).toMatchObject({ score: 0, is_correct: 0 });
    // The teacher's manual grade stays although the key now says "banana".
    expect(await resp(q.id, s3.id, item)).toMatchObject({ score: 0.5 });
    expect(await sub(q.id, s1.id)).toMatchObject({ status: 'graded', auto_score: 2, total_score: 2 });
    expect(await sub(q.id, s3.id)).toMatchObject({ status: 'graded', manual_score: 0.5, total_score: 0.5 });
    expect(await errCode(await putKey(lc, q, rev, 'x'))).toBe('common.errConflict');

    // Removing the key: automatic scores are gone → those papers need grading again.
    expect((await putKey(lc, q, rev + 1, null)).status).toBe(200);
    expect(await resp(q.id, s1.id, item)).toMatchObject({ score: null, is_correct: null });
    expect(await sub(q.id, s1.id)).toMatchObject({ status: 'submitted', total_score: 0 });
    expect(await sub(q.id, s3.id)).toMatchObject({ status: 'graded', total_score: 0.5 });

    // Re-open the same run: what was handed in keeps its D1 score; a paper handed in only now is scored with the new key.
    expect((await putKey(lc, q, rev + 2, 'apple')).status).toBe(200);
    await playQuestion(lc, q as unknown as Question, { allow_revise: true });
    expect(await errCode(await handIn(s2, q, 'apple'))).toBe('live.errAlreadyAnswered');
    await handIn(s4, q, 'apple');
    await settle(lc, q);
    expect(await resp(q.id, s1.id, item)).toMatchObject({ score: 2, is_correct: 1 });
    expect(await resp(q.id, s2.id, item)).toMatchObject({ score: 0, is_correct: 0 });
    expect(await resp(q.id, s4.id, item)).toMatchObject({ score: 2, is_correct: 1, graded_at: null });

    // After a reset the key is still editable (ready, run 2); earlier runs are not rescored.
    expect((await call('POST', `/activities/${q.id}/reset`, { headers: lc.staffHeaders })).status).toBe(200);
    const after = await staffExam(lc, q.id);
    expect((await putKey(lc, q, after.rev, 'pear')).status).toBe(200);
    expect(await resp(q.id, s1.id, item)).toMatchObject({ score: 2 });
    // Only text items without an image answer take a key.
    const mixed = await createExam(lc, [{ type: 'text', require_image: true, prompt: 'photo', points: 1 }]);
    expect(await (await putKey(lc, mixed, mixed.rev, 'a')).json()).toMatchObject({
      error: { fields: { correct_text: 'exam.validation.keyTextOnly' } },
    });
  });
});
