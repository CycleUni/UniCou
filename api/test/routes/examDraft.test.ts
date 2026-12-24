import { d1 } from '../pg';
/**
 * Exam drafts (SDD §22.70): the App's best-effort server copy of a paper in progress. A draft survives a DO
 * restart, is the student's own (nobody else reads it, and no result view counts it), and becomes a submission
 * only when the exam seals without the student's own hand-in.
 */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { advance, drainAlarms, evictDurableObject, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';

interface ExamItem {
  id: string;
  options: { id: string; label: string }[];
}
interface Exam {
  id: string;
  items: ExamItem[];
}

const ITEMS = [
  { type: 'single', prompt: 'Capital?', points: 2, options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }] },
  { type: 'text', prompt: 'Explain.', points: 3 },
];

async function openExam(lc: LiveCourse, over: Record<string, unknown> = {}): Promise<Exam> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Midterm', items: ITEMS, ...over },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(201);
  const q = await res.json<Exam>();
  await playQuestion(lc, q as unknown as Question);
  return q;
}

const opt = (q: Exam, label: string) => q.items[0]?.options.find((o) => o.label === label)?.id ?? '';
const item = (q: Exam, i: number) => q.items[i]?.id ?? '';

const putDraft = async (s: TestUser, q: Exam, answers: unknown[], seq = 1) =>
  call('PUT', `/activities/${q.id}/draft`, { body: { seq, answers }, headers: await bearer(s) });
const getDraft = async (s: TestUser, q: Exam) => call('GET', `/activities/${q.id}/draft`, { headers: await bearer(s) });
const handIn = async (s: TestUser, q: Exam, answers: unknown[]) =>
  call('POST', `/activities/${q.id}/submission`, {
    body: { answers },
    headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
  });

const subOf = (aid: string, uid: string) =>
  d1
    .prepare(`SELECT status, auto_score, total_score, submitted_at FROM submissions WHERE activity_id = ? AND respondent_key = ?`)
    .bind(aid, `u:${uid}`)
    .first<{ status: string; auto_score: number | null; total_score: number | null; submitted_at: number | null }>();

async function settle(lc: LiveCourse, q: Exam) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
}

describe('exam drafts (SDD §22.70)', () => {
  it('saves, reads back, ignores an older seq, and survives a DO restart', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    const first = await putDraft(s, q, [{ item_id: item(q, 1), answer: { text: 'half an ess' } }], 5);
    expect(first.status).toBe(200);
    expect(await first.json()).toMatchObject({ saved: 1, rejected: [], seq: 5 });
    // A reordered older request never replaces the newer draft.
    const stale = await putDraft(s, q, [{ item_id: item(q, 1), answer: { text: 'older' } }], 3);
    expect(await stale.json()).toMatchObject({ seq: 5 });
    await evictDurableObject(lc.stub);
    const back = await (await getDraft(s, q)).json<{ draft: { answers: { item_id: string; answer: unknown }[]; seq: number } | null }>();
    expect(back.draft?.seq).toBe(5);
    expect(back.draft?.answers).toEqual([{ item_id: item(q, 1), answer: { text: 'half an ess' } }]);
  });

  it('lists answers that do not fit or do not belong to the paper', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    const res = await putDraft(s, q, [
      { item_id: item(q, 0), answer: { text: 'wrong shape for a single choice' } },
      { item_id: item(q, 1), answer: { text: 'fine' } },
    ]);
    expect(await res.json()).toMatchObject({ saved: 1, rejected: [item(q, 0)] });
    const stranger = crypto.randomUUID();
    const other = await putDraft(s, q, [{ item_id: stranger, answer: { text: 'x' } }], 2);
    expect(await other.json()).toMatchObject({ saved: 0, rejected: [stranger] });
  });

  it('is refused after hand-in and after the exam closed, and for a question', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    expect((await handIn(s1, q, [])).status).toBe(200);
    expect(await errCode(await putDraft(s1, q, []))).toBe('live.errAlreadyAnswered');
    await settle(lc, q);
    expect(await errCode(await putDraft(s2, q, []))).toBe('live.errClosed');
    expect((await (await getDraft(s2, q)).json<{ draft: unknown }>()).draft).toBeNull();
  });

  it('never leaks: not to another student, not to staff, not into results while the exam is open', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await putDraft(s1, q, [{ item_id: item(q, 0), answer: { options: [opt(q, 'Taipei')] } }]);
    expect((await (await getDraft(s2, q)).json<{ draft: unknown }>()).draft).toBeNull();
    expect((await call('GET', `/activities/${q.id}/draft`, { headers: lc.staffHeaders })).status).toBe(403);
    expect((await call('PUT', `/activities/${q.id}/draft`, { body: { seq: 1, answers: [] }, headers: lc.staffHeaders })).status).toBe(403);
    const responses = await call('GET', `/activities/${q.id}/responses`, { headers: lc.staffHeaders });
    expect(JSON.stringify(await responses.json())).not.toContain(opt(q, 'Taipei'));
    const stats = await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders });
    expect(await stats.json()).toMatchObject({ stats: { answered_count: 0 } });
  });

  it('settles a draft into a scored submission at close; a hand-in wins; no draft stays in progress', async () => {
    const lc = await liveCourse(3);
    const [s1 = lc.teacher, s2 = lc.teacher, s3 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    // s1 never handed in; s2 handed in and also saved an older draft first; s3 only opened the paper.
    await putDraft(s1, q, [
      { item_id: item(q, 0), answer: { options: [opt(q, 'Taipei')] } },
      { item_id: item(q, 1), answer: { text: 'my essay' } },
    ]);
    await putDraft(s2, q, [{ item_id: item(q, 0), answer: { options: [opt(q, 'Tainan')] } }]);
    expect((await handIn(s2, q, [{ item_id: item(q, 0), answer: { options: [opt(q, 'Taipei')] } }])).status).toBe(200);
    await call('GET', `/activities/${q.id}`, { headers: await bearer(s3) });
    advance(1000);
    await settle(lc, q);
    expect(await subOf(q.id, s1.id)).toMatchObject({ status: 'submitted', auto_score: 2, total_score: 2 });
    const kept = await d1
      .prepare(`SELECT answer_json FROM responses WHERE activity_id = ? AND user_id = ? AND item_id = ?`)
      .bind(q.id, s1.id, item(q, 1))
      .first<{ answer_json: string }>();
    expect(kept?.answer_json).toContain('my essay');
    // The explicit hand-in is untouched by the older draft.
    expect(await subOf(q.id, s2.id)).toMatchObject({ status: 'graded', auto_score: 2 });
    expect(await subOf(q.id, s3.id)).toMatchObject({ status: 'in_progress', total_score: null });
  });

  it('takes the papers sent on hearing that the teacher ended the exam, newer than any draft', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await putDraft(s1, q, [{ item_id: item(q, 1), answer: { text: 'twenty seconds old' } }]);
    await putDraft(s2, q, [{ item_id: item(q, 1), answer: { text: 'only a draft' } }]);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    advance(4000); // a slow network
    expect((await handIn(s1, q, [{ item_id: item(q, 1), answer: { text: 'the last sentence too' } }])).status).toBe(200);
    advance(2000);
    expect(await errCode(await handIn(s2, q, [{ item_id: item(q, 1), answer: { text: 'too late' } }]))).toBe('live.errClosed');
    await drainAlarms(lc.stub);
    const kept = await d1.prepare(`SELECT answer_json FROM responses WHERE activity_id = ?`).bind(q.id).all<{ answer_json: string }>();
    expect(kept.results.map((r) => r.answer_json).sort()).toEqual([
      JSON.stringify({ text: 'only a draft' }),
      JSON.stringify({ text: 'the last sentence too' }),
    ]);
  });

  it('a blank page handing itself in at the end never replaces the answers saved from another device', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await putDraft(s1, q, [{ item_id: item(q, 1), answer: { text: 'written on my laptop' } }]);
    // While the exam goes on, handing in a blank paper is the student's own decision.
    await putDraft(s2, q, [{ item_id: item(q, 1), answer: { text: 'taken back' } }]);
    expect((await handIn(s2, q, [])).status).toBe(200);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    expect((await handIn(s1, q, [])).status).toBe(200); // the phone, where the paper lay open untouched
    await drainAlarms(lc.stub);
    const kept = await d1
      .prepare(`SELECT user_id, answer_json FROM responses WHERE activity_id = ?`)
      .bind(q.id)
      .all<{ user_id: string; answer_json: string }>();
    expect(kept.results).toEqual([{ user_id: s1.id, answer_json: JSON.stringify({ text: 'written on my laptop' }) }]);
  });
});
