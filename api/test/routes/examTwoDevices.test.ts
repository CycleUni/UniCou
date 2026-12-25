/**
 * Exam drafts and hand-ins from two devices of one student (SDD §22.70): a save says which draft it builds on, an automatic
 * hand-in can name the server's draft as the paper or say which items it changed, and at the end the other device's answers may
 * still replace a paper taken from the draft once.
 */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { advance, clock, drainAlarms, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';
import { d1 } from '../pg';

const MIN = 60_000;
const ITEMS = [
  { type: 'single', prompt: 'Capital?', points: 2, options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }] },
  { type: 'text', prompt: 'Explain.', points: 3 },
];

interface Saved {
  seq: number;
  saved?: number;
  stale?: boolean;
  rejected: string[];
  draft?: { seq: number; saved_at: number; answers: { item_id: string; answer: unknown }[] };
}
interface HandedIn {
  submission_id: string;
  rev: number;
  from_draft?: boolean;
  merged?: boolean;
  answers: { item_id: string }[];
}

async function openExam(lc: LiveCourse, over: Record<string, unknown> = {}): Promise<Question> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Midterm', items: ITEMS, duration_sec: 600, ...over },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(201);
  const q = await res.json<Question>();
  await playQuestion(lc, q);
  return q;
}
const item = (q: Question, i: number) => q.items[i]?.id ?? '';
const pick = (q: Question, label = 'Taipei') => ({
  item_id: item(q, 0),
  answer: { options: [q.items[0]?.options.find((o) => o.label === label)?.id ?? ''] },
});
const essay = (q: Question, text: string) => ({ item_id: item(q, 1), answer: { text } });

const put = async (s: TestUser, q: Question, body: Record<string, unknown>) =>
  call('PUT', `/activities/${q.id}/draft`, { body, headers: await bearer(s) });
const save = async (s: TestUser, q: Question, body: Record<string, unknown>): Promise<Saved> => {
  const res = await put(s, q, body);
  expect(res.status, await res.clone().text()).toBe(200);
  return res.json();
};
const held = async (s: TestUser, q: Question) =>
  (await (await call('GET', `/activities/${q.id}/draft`, { headers: await bearer(s) })).json<{ draft: Saved['draft'] | null }>()).draft;
const send = async (s: TestUser, q: Question, body: Record<string, unknown>, key: string = crypto.randomUUID()) =>
  call('POST', `/activities/${q.id}/submission`, { body, headers: { ...(await bearer(s)), 'Idempotency-Key': key } });
const handIn = async (s: TestUser, q: Question, body: Record<string, unknown>, key?: string): Promise<HandedIn> => {
  const res = await send(s, q, body, key);
  expect(res.status, await res.clone().text()).toBe(200);
  return res.json();
};
const close = async (lc: LiveCourse, q: Question) => {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
};
const setWindow = async (lc: LiveCourse, q: Question, s: TestUser, body: Record<string, unknown>) => {
  const res = await call('PUT', `/activities/${q.id}/windows/${s.id}`, { body: { reason: 'other', ...body }, headers: lc.staffHeaders });
  expect(res.status, await res.clone().text()).toBe(200);
};
/** What the student's paper is once settled: answers by item, and its scores. */
async function paper(q: Question, s: TestUser) {
  const rows = await d1
    .prepare(`SELECT item_id, answer_json FROM responses WHERE activity_id = ? AND user_id = ?`)
    .bind(q.id, s.id)
    .all<{ item_id: string; answer_json: string }>();
  const sub = await d1
    .prepare(`SELECT status, auto_score FROM submissions WHERE activity_id = ? AND respondent_key = ?`)
    .bind(q.id, `u:${s.id}`)
    .first<{ status: string; auto_score: number | null }>();
  const by = new Map(rows.results.map((r) => [r.item_id, JSON.parse(r.answer_json) as { text?: string; options?: string[] }]));
  return {
    status: sub?.status,
    auto: sub?.auto_score ?? null,
    choice: by.get(item(q, 0))?.options?.[0] ?? null,
    text: by.get(item(q, 1))?.text ?? null,
  };
}

describe('a draft says which one it builds on', () => {
  it('an older page cannot wipe what another device saved; it gets that draft and can build on it', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    // The laptop and the phone take turns, each knowing only its own last save.
    expect(await save(s, q, { seq: 10, base: null, answers: [pick(q)] })).toMatchObject({ seq: 10, saved: 1, rejected: [] });
    const laptop = await save(s, q, { seq: 11, base: 10, answers: [pick(q), essay(q, 'laptop')] });
    expect(laptop).toMatchObject({ seq: 11, saved: 2 });
    expect(laptop.stale).toBeUndefined();
    const phone = await save(s, q, { seq: 999, base: 10, answers: [pick(q, 'Tainan')] });
    expect(phone).toEqual({
      stale: true,
      seq: 11,
      saved_at: clock(),
      saved: 2,
      rejected: [],
      draft: { seq: 11, saved_at: clock(), answers: [pick(q), essay(q, 'laptop')] },
    });
    expect((await held(s, q))?.answers).toEqual([pick(q), essay(q, 'laptop')]);
    expect(await save(s, q, { seq: 999, base: 11, answers: [essay(q, 'both')] })).toMatchObject({ seq: 999, saved: 1 });
    expect(await save(s, q, { seq: 12, base: 11, answers: [essay(q, 'laptop again')] })).toMatchObject({ stale: true, seq: 999 });
    // A clock behind the other device's: the base matches, so it is stored, above the held one.
    expect(await save(s, q, { seq: 12, base: 999, answers: [essay(q, 'merged')] })).toMatchObject({ seq: 1000, saved: 1 });
    expect(await held(s, q)).toMatchObject({ seq: 1000, answers: [essay(q, 'merged')] });
  });

  it('base null with a draft held is stale; without one any base is stored', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await save(a, q, { seq: 5, answers: [essay(q, 'first')] });
    expect(await save(a, q, { seq: 6, base: null, answers: [] })).toMatchObject({ stale: true, seq: 5, draft: { seq: 5 } });
    expect(await save(b, q, { seq: 7, base: 3, answers: [essay(q, 'mine')] })).toMatchObject({ seq: 7, saved: 1 });
  });

  it('a retry answers as stored; the same number from another device with other answers does not', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await save(s, q, { seq: 1, base: null, answers: [] });
    const body = { seq: 2, base: 1, answers: [essay(q, 'once')] };
    const first = await save(s, q, body);
    advance(5000);
    expect(await save(s, q, body)).toEqual(first);
    expect(await save(s, q, { seq: 2, base: 1, answers: [essay(q, 'other device')] })).toMatchObject({ stale: true, seq: 2 });
    expect((await held(s, q))?.answers).toEqual([essay(q, 'once')]);
  });

  it('of two saves at once on the same base exactly one is stored', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await save(s, q, { seq: 1, base: null, answers: [] });
    const both = await Promise.all([
      save(s, q, { seq: 20, base: 1, answers: [essay(q, 'a')] }),
      save(s, q, { seq: 21, base: 1, answers: [essay(q, 'b')] }),
    ]);
    const stored = both.filter((r) => r.stale !== true);
    expect(stored).toHaveLength(1);
    expect((await held(s, q))?.seq).toBe(stored[0]?.seq);
    expect(both.find((r) => r.stale === true)?.draft?.seq).toBe(stored[0]?.seq);
  });

  it('a save for another run is refused; without the new fields the higher seq still wins', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    expect(await save(s, q, { seq: 5, run_no: 1, answers: [essay(q, 'this run')] })).toMatchObject({ seq: 5 });
    const old = await put(s, q, { seq: 6, run_no: 2, answers: [essay(q, 'another run')] });
    expect(old.status).toBe(409);
    expect(await errCode(old)).toBe('exam.errStaleRun');
    const lower = await save(s, q, { seq: 3, answers: [essay(q, 'late')] });
    expect(lower).toMatchObject({ seq: 5 });
    expect(lower).not.toHaveProperty('stale');
    expect(await save(s, q, { seq: 8, answers: [essay(q, 'older App')] })).toMatchObject({ seq: 8 });
    expect((await held(s, q))?.answers).toEqual([essay(q, 'older App')]);
  });
});

describe('a hand-in that takes the held draft', () => {
  it('is that draft whatever the page sent, scored and idempotent; with none held it is the paper sent', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await save(a, q, { seq: 1, answers: [pick(q), essay(q, 'newest')] });
    const key = crypto.randomUUID();
    const body = { from_draft: true, answers: [pick(q, 'Tainan')] };
    const first = await handIn(a, q, body, key);
    expect(first).toMatchObject({ from_draft: true });
    expect(first.answers.map((x) => x.item_id)).toEqual([item(q, 0), item(q, 1)]);
    const again = await send(a, q, body, key);
    expect(again.headers.get('Idempotent-Replayed')).toBe('true');
    expect(await again.json()).toEqual(first);
    expect(await errCode(await send(a, q, { answers: body.answers }, key))).toBe('common.errIdempotencyMismatch');
    const sent = await handIn(b, q, { from_draft: true, answers: [pick(q)] });
    expect(sent).not.toHaveProperty('from_draft');
    expect(sent.answers).toHaveLength(1);
    await close(lc, q);
    await drainAlarms(lc.stub);
    expect(await paper(q, a)).toMatchObject({ status: 'submitted', auto: 2, choice: pick(q).answer.options[0], text: 'newest' });
    expect(await paper(q, b)).toMatchObject({ auto: 2, text: null });
  });

  it('works at the class’s end, after an own extension and in a make-up', async () => {
    const lc = await liveCourse(3);
    const [a = lc.teacher, b = lc.teacher, c = lc.teacher] = lc.students;
    const q = await openExam(lc);
    const opened = clock();
    await setWindow(lc, q, b, { extra_sec: 300 });
    await setWindow(lc, q, c, { makeup_starts_at: opened + 60 * MIN, makeup_ends_at: opened + 70 * MIN });
    await save(a, q, { seq: 1, answers: [essay(q, 'class')] });
    await save(b, q, { seq: 1, answers: [essay(q, 'extended')] });
    advance(10 * MIN + 500);
    expect(await handIn(a, q, { from_draft: true, answers: [essay(q, 'stale')] })).toMatchObject({ from_draft: true });
    advance(5 * MIN);
    expect(await handIn(b, q, { from_draft: true, answers: [] })).toMatchObject({ from_draft: true });
    await drainAlarms(lc.stub);
    advance(opened + 61 * MIN - clock());
    await call('GET', `/activities/${q.id}`, { headers: await bearer(c) }); // opening the paper starts the make-up
    await save(c, q, { seq: 1, base: null, answers: [essay(q, 'make-up')] });
    advance(9 * MIN + 500);
    expect(await handIn(c, q, { from_draft: true, answers: [essay(q, 'stale')] })).toMatchObject({ from_draft: true });
    await drainAlarms(lc.stub);
    expect((await paper(q, a)).text).toBe('class');
    expect((await paper(q, b)).text).toBe('extended');
    expect((await paper(q, c)).text).toBe('make-up');
  });

  it('of a drawn paper takes the student’s own items', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const text = (prompt: string) => ({ type: 'text', prompt, points: 1, draw_group: 'a' });
    const q = await openExam(lc, { items: [text('1'), text('2')], exam: { draw_groups: [{ key: 'a', title: 'A', pick: 1 }] } });
    const mine = (await (await call('GET', `/activities/${q.id}`, { headers: await bearer(s) })).json<Question>()).items[0]?.id ?? '';
    const other = q.items.find((i) => i.id !== mine)?.id ?? '';
    const answer = { text: 'mine' };
    expect(await errCode(await put(s, q, { seq: 1, base: null, answers: [{ item_id: other, answer }] }))).toBe('exam.errItemNotAssigned');
    await save(s, q, { seq: 1, base: null, answers: [{ item_id: mine, answer }] });
    await close(lc, q);
    const done = await handIn(s, q, { from_draft: true, answers: [] });
    expect(done.answers.map((x) => x.item_id)).toEqual([mine]);
    expect(await errCode(await send(s, q, { answers: [{ item_id: other, answer }] }))).toBe('exam.errItemNotAssigned');
    expect(await handIn(s, q, { answers: [{ item_id: mine, answer: { text: 'newer' } }] })).toMatchObject({ rev: done.rev + 1 });
  });

  it('never overwrites a paper handed in, also with revising on, and keeps to the student’s own time', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await openExam(lc, { allow_revise: true });
    await save(a, q, { seq: 1, answers: [essay(q, 'draft')] });
    await save(b, q, { seq: 1, answers: [essay(q, 'draft')] });
    await handIn(a, q, { answers: [essay(q, 'pressed')] });
    expect(await errCode(await send(a, q, { from_draft: true, answers: [] }))).toBe('live.errAlreadyAnswered');
    advance(10 * MIN + 2000);
    expect(await errCode(await send(b, q, { from_draft: true, answers: [] }))).toBe('live.errTimeUp');
    await drainAlarms(lc.stub);
    expect((await paper(q, a)).text).toBe('pressed');
    expect((await paper(q, b)).text).toBe('draft');
  });
});

describe('two devices handing in at the end', () => {
  it('the other device’s answers replace the draft’s, whole and once, also with revising off', async () => {
    for (const allow_revise of [false, true]) {
      const lc = await liveCourse(1);
      const [s = lc.teacher] = lc.students;
      const q = await openExam(lc, { allow_revise });
      await save(s, q, { seq: 1, answers: [pick(q, 'Tainan'), essay(q, 'saved')] });
      await close(lc, q);
      const first = await handIn(s, q, { from_draft: true, answers: [] });
      advance(1000);
      const second = await handIn(s, q, { answers: [pick(q)] });
      expect(second).toMatchObject({ submission_id: first.submission_id, rev: first.rev + 1 });
      expect(second).not.toHaveProperty('from_draft');
      expect(await errCode(await send(s, q, { answers: [essay(q, 'third')] }))).toBe('live.errAlreadyAnswered');
      const stats = await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders });
      expect(await stats.json()).toMatchObject({ stats: { answered_count: 1 } });
      await drainAlarms(lc.stub);
      expect(await paper(q, s)).toEqual({ status: 'graded', auto: 2, choice: pick(q).answer.options[0], text: null });
      const n = await d1.prepare(`SELECT count(*) AS n FROM submissions WHERE activity_id = ?`).bind(q.id).first<{ n: number }>();
      expect(Number(n?.n)).toBe(1);
    }
  });

  it('in the other order the answers stay; a blank paper or a second draft replaces nothing', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await save(a, q, { seq: 1, answers: [essay(q, 'saved')] });
    await save(b, q, { seq: 1, answers: [essay(q, 'saved')] });
    await close(lc, q);
    await handIn(a, q, { answers: [essay(q, 'written since')] });
    expect(await errCode(await send(a, q, { from_draft: true, answers: [] }))).toBe('live.errAlreadyAnswered');
    await handIn(b, q, { from_draft: true, answers: [] });
    expect(await errCode(await send(b, q, { answers: [] }))).toBe('live.errAlreadyAnswered');
    expect(await errCode(await send(b, q, { from_draft: true, answers: [essay(q, 'x')] }))).toBe('live.errAlreadyAnswered');
    await drainAlarms(lc.stub);
    expect((await paper(q, a)).text).toBe('written since');
    expect((await paper(q, b)).text).toBe('saved');
  });

  it('not after the grace, not long after the first, and not over an ordinary hand-in', async () => {
    const lc = await liveCourse(3);
    const [a = lc.teacher, b = lc.teacher, c = lc.teacher] = lc.students;
    const q = await openExam(lc);
    for (const s of [a, b, c]) await save(s, q, { seq: 1, answers: [essay(q, 'saved')] });
    // Mid-exam: ten seconds, or a paper handed in unwatched could be written on until the end.
    await handIn(b, q, { from_draft: true, answers: [] });
    advance(10_001);
    expect(await errCode(await send(b, q, { answers: [essay(q, 'much later')] }))).toBe('live.errAlreadyAnswered');
    await handIn(c, q, { answers: [essay(q, 'pressed')] });
    expect(await errCode(await send(c, q, { answers: [essay(q, 'again')] }))).toBe('live.errAlreadyAnswered');
    await close(lc, q);
    await handIn(a, q, { from_draft: true, answers: [] });
    advance(5001);
    expect(await errCode(await send(a, q, { answers: [essay(q, 'too late')] }))).toBe('live.errClosed');
    await drainAlarms(lc.stub);
    expect((await paper(q, a)).text).toBe('saved');
    expect((await paper(q, b)).text).toBe('saved');
    expect((await paper(q, c)).text).toBe('pressed');
  });
});

describe('an automatic hand-in that says what it changed', () => {
  const both = (q: Question, label: string, text: string) => [pick(q, label), essay(q, text)];
  const settled = async (lc: LiveCourse, q: Question, s: TestUser) => {
    await drainAlarms(lc.stub);
    return paper(q, s);
  };

  it('keeps what the other device wrote: the rest is the held draft’s, emptied items included', async () => {
    const lc = await liveCourse(3);
    const [a = lc.teacher, b = lc.teacher, c = lc.teacher] = lc.students;
    const q = await openExam(lc);
    // The page is old: it shows Tainan and an old text; the draft has since been written on elsewhere.
    for (const s of [a, b]) await save(s, q, { seq: 1, answers: both(q, 'Taipei', 'written on the other device') });
    await save(c, q, { seq: 1, answers: [essay(q, 'only this')] });
    await close(lc, q);
    const key = crypto.randomUUID();
    const body = { answers: both(q, 'Tainan', 'one more word'), changed: [item(q, 1)] };
    const first = await handIn(a, q, body, key);
    expect(first).toMatchObject({ merged: true });
    expect(first).not.toHaveProperty('from_draft');
    expect(first.answers.map((x) => x.item_id).sort()).toEqual([item(q, 0), item(q, 1)].sort());
    const again = await send(a, q, body, key);
    expect(again.headers.get('Idempotent-Replayed')).toBe('true');
    expect(await again.json()).toEqual(first);
    for (const other of [{ answers: body.answers }, { ...body, changed: [item(q, 0)] }, { answers: body.answers, from_draft: true }])
      expect(await errCode(await send(a, q, other, key))).toBe('common.errIdempotencyMismatch');
    // Changed and not among the answers: emptied here. An item only the page has was emptied there.
    expect((await handIn(b, q, { answers: [pick(q, 'Tainan')], changed: [item(q, 1)] })).answers.map((x) => x.item_id)).toEqual([
      item(q, 0),
    ]);
    expect(await handIn(c, q, { answers: both(q, 'Tainan', 'x'), changed: [] })).toMatchObject({ merged: true });
    expect(await settled(lc, q, a)).toMatchObject({ auto: 2, choice: pick(q).answer.options[0], text: 'one more word' });
    expect(await settled(lc, q, b)).toMatchObject({ choice: pick(q).answer.options[0], text: null });
    expect(await settled(lc, q, c)).toMatchObject({ choice: null, text: 'only this' });
  });

  it('gives the same paper in either order with the other device’s from_draft, and replaces it only once', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await openExam(lc);
    for (const s of [a, b]) await save(s, q, { seq: 1, answers: both(q, 'Taipei', 'saved') });
    await close(lc, q);
    const mine = { answers: both(q, 'Tainan', 'one more word'), changed: [item(q, 1)] };
    const first = await handIn(a, q, { from_draft: true, answers: [] });
    expect(await handIn(a, q, mine)).toMatchObject({ merged: true, rev: first.rev + 1 });
    expect(await errCode(await send(a, q, mine))).toBe('live.errAlreadyAnswered');
    await handIn(b, q, mine);
    expect(await errCode(await send(b, q, { from_draft: true, answers: [] }))).toBe('live.errAlreadyAnswered');
    const want = { choice: pick(q).answer.options[0], text: 'one more word' };
    expect(await settled(lc, q, a)).toMatchObject(want);
    expect(await settled(lc, q, b)).toMatchObject(want);
  });

  it('emptying the last item replaces a draft’s paper too; saying that nothing changed does not', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await save(s, q, { seq: 1, answers: both(q, 'Taipei', 'saved') });
    await close(lc, q);
    await handIn(s, q, { from_draft: true, answers: [] });
    expect(await errCode(await send(s, q, { answers: both(q, 'Tainan', 'x'), changed: [] }))).toBe('live.errAlreadyAnswered');
    expect(await handIn(s, q, { answers: [], changed: [item(q, 1)] })).toMatchObject({ merged: true });
    expect(await settled(lc, q, s)).toMatchObject({ choice: pick(q).answer.options[0], text: null });
  });

  it('without a draft held is the paper sent; a paper handed in by hand is not touched', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await openExam(lc, { allow_revise: true });
    const sent = await handIn(a, q, { answers: both(q, 'Taipei', 'all of it'), changed: [item(q, 1)] });
    expect(sent).not.toHaveProperty('merged');
    expect(sent.answers).toHaveLength(2);
    await save(b, q, { seq: 1, answers: [essay(q, 'old draft')] });
    await handIn(b, q, { answers: both(q, 'Taipei', 'pressed') });
    advance(20_000);
    const later = await send(b, q, { answers: both(q, 'Tainan', 'revised'), changed: [item(q, 1)] });
    expect(await errCode(later)).toBe('live.errAlreadyAnswered');
    await close(lc, q);
    expect(await settled(lc, q, a)).toMatchObject({ choice: pick(q).answer.options[0], text: 'all of it' });
    expect(await settled(lc, q, b)).toMatchObject({ choice: pick(q).answer.options[0], text: 'pressed' });
  });

  it('a page that has not heard of the pressed hand-in changes nothing, with no draft held or an older one', async () => {
    for (const drafted of [false, true]) {
      const lc = await liveCourse(1);
      const [s = lc.teacher] = lc.students;
      const q = await openExam(lc, { allow_revise: true });
      if (drafted) await save(s, q, { seq: 1, answers: both(q, 'Tainan', 'old draft') });
      await handIn(s, q, { answers: both(q, 'Taipei', 'pressed') });
      await close(lc, q);
      const auto = await send(s, q, { answers: both(q, 'Tainan', 'one more word'), changed: [item(q, 1)] });
      expect(await errCode(auto)).toBe('live.errAlreadyAnswered');
      expect(await settled(lc, q, s)).toMatchObject({ auto: 2, choice: pick(q).answer.options[0], text: 'pressed' });
    }
  });

  it('refuses items that are not in the paper, and changed together with from_draft', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await save(s, q, { seq: 1, answers: [essay(q, 'saved')] });
    const strange = crypto.randomUUID();
    const asAnswer = await send(s, q, { answers: [{ item_id: strange, answer: { text: 'x' } }] });
    const asChanged = await send(s, q, { answers: [], changed: [strange] });
    expect([asChanged.status, await errCode(asChanged)]).toEqual([asAnswer.status, await errCode(asAnswer)]);
    expect((await send(s, q, { answers: [], changed: [item(q, 1)], from_draft: true })).status).toBe(400);
    expect((await send(s, q, { answers: [], changed: [item(q, 1), item(q, 1)] })).status).toBe(400);

    const text = (prompt: string) => ({ type: 'text', prompt, points: 1, draw_group: 'a' });
    const drawn = await openExam(lc, { items: [text('1'), text('2')], exam: { draw_groups: [{ key: 'a', title: 'A', pick: 1 }] } });
    const mine = (await (await call('GET', `/activities/${drawn.id}`, { headers: await bearer(s) })).json<Question>()).items[0]?.id ?? '';
    const other = drawn.items.find((i) => i.id !== mine)?.id ?? '';
    expect(await errCode(await send(s, drawn, { answers: [], changed: [other] }))).toBe('exam.errItemNotAssigned');
    await save(s, drawn, { seq: 1, answers: [{ item_id: mine, answer: { text: 'mine' } }] });
    expect((await handIn(s, drawn, { answers: [], changed: [] })).answers.map((x) => x.item_id)).toEqual([mine]);
  });

  it('a draft’s answer that no longer fits is left out, the rest is the paper', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await openExam(lc);
    for (const s of [a, b]) await save(s, q, { seq: 1, answers: both(q, 'Taipei', 'saved') });
    await runInDurableObject(lc.stub, (_i, state) => {
      const gone = JSON.stringify([
        { itemId: item(q, 0), answerJson: '{"options":["gone"]}' },
        { itemId: item(q, 1), answerJson: '{"text":"saved"}' },
      ]);
      state.storage.sql.exec(`UPDATE live_exam_drafts SET answers_json = ? WHERE activity_id = ?`, gone, q.id);
    });
    expect((await handIn(a, q, { from_draft: true, answers: [] })).answers.map((x) => x.item_id)).toEqual([item(q, 1)]);
    expect((await handIn(b, q, { answers: [], changed: [] })).answers.map((x) => x.item_id)).toEqual([item(q, 1)]);
    // What the page itself sends must fit.
    expect(
      (await send(a, q, { answers: [{ item_id: item(q, 0), answer: { options: [crypto.randomUUID()] } }], changed: [item(q, 0)] })).status,
    ).toBe(400);
  });
});

describe('what may not be replaced', () => {
  it('a paper once the results are shown', async () => {
    const lc = await liveCourse(1);
    const [a = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await save(a, q, { seq: 1, answers: [essay(q, 'saved')] });
    await handIn(a, q, { from_draft: true, answers: [] });
    expect((await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders })).status).toBe(200);
    expect(await errCode(await send(a, q, { answers: [essay(q, 'after the key')] }))).toBe('live.errAlreadyAnswered');
  });

  it('a paper that a blank page took from the draft at the end', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await openExam(lc);
    await save(s, q, { seq: 1, answers: [essay(q, 'saved')] });
    await close(lc, q);
    expect(await handIn(s, q, { answers: [] })).toMatchObject({ from_draft: true });
    expect(await errCode(await send(s, q, { answers: [essay(q, 'second')] }))).toBe('live.errAlreadyAnswered');
  });
});
