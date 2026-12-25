/**
 * Parts of exams and question sets (SDD §22.96): `items[].section`, where it is kept and shown, what an App that does not know it does to
 * it, and that it is withheld with the questions.
 */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { examOrder } from '../../src/durable-objects/live/policies/exam';
import { unwrap } from '../../src/services/live/liveClient';
import { call } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { connect, drainAlarms, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';

interface Item {
  id: string;
  type: string;
  prompt: string;
  section?: string | null;
  options: { id: string; label: string }[];
}
interface Act {
  id: string;
  rev: number;
  order_seed: number;
  items: Item[];
}
type Body = Record<string, unknown>;

const text = (prompt: string, over: Body & { section?: string | null } = {}): Body & { section?: string | null } => ({
  type: 'text',
  prompt,
  points: 1,
  ...over,
});
const ONE = 'Part one: networks';
const TWO = 'Part two: services';
const PAPER = [text('q0'), text('q1', { section: ONE }), text('q2', { section: ONE }), text('q3', { section: TWO })];

const post = (lc: LiveCourse, body: Body) => call('POST', `/courses/${lc.cid}/activities`, { body, headers: lc.staffHeaders });
async function create(lc: LiveCourse, over: Body = {}): Promise<Act> {
  const res = await post(lc, { kind: 'exam', title: 'Midterm', items: PAPER, ...over });
  expect(res.status, await res.clone().text()).toBe(201);
  return res.json();
}
async function save(lc: LiveCourse, a: Act, items: Body[]): Promise<Act> {
  const res = await call('PUT', `/activities/${a.id}`, { body: { rev: a.rev, items }, headers: lc.staffHeaders });
  expect(res.status, await res.clone().text()).toBe(200);
  return res.json();
}
const get = async <T = Act>(path: string, headers: Record<string, string>): Promise<T> => {
  const res = await call('GET', path, { headers });
  expect(res.status, await res.clone().text()).toBe(200);
  return res.json();
};
const sections = (a: { items: Item[] }) => a.items.map((i) => i.section ?? null);
const fieldsOf = async (res: Response) => {
  expect(res.status).toBe(400);
  return (await res.json<{ error: { fields?: Record<string, string> } }>()).error.fields;
};
const settle = async (lc: LiveCourse, id: string) => {
  expect((await call('POST', `/activities/${id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
};
const handIn = async (a: Act, s: TestUser) => {
  const res = await call('POST', `/activities/${a.id}/submission`, {
    body: { answers: a.items.map((i) => ({ item_id: i.id, answer: { text: 'x' } })) },
    headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
  });
  expect(res.status, await res.clone().text()).toBe(200);
};

describe('items[].section', () => {
  it('is stored trimmed for exams and sets, blank as none, and left out of the answer where there is none', async () => {
    const lc = await liveCourse(0);
    for (const kind of ['exam', 'set']) {
      const a = await create(lc, { kind, items: [text('a', { section: `  ${ONE} ` }), text('b', { section: '  ' }), text('c')] });
      expect(sections(a)).toEqual([ONE, null, null]);
      expect(a.items.map((i) => 'section' in i)).toEqual([true, false, false]);
      expect(sections(await get(`/activities/${a.id}`, lc.staffHeaders))).toEqual([ONE, null, null]);
    }
  });

  it('refuses a heading that is too long, not one line, or on another kind', async () => {
    const lc = await liveCourse(0);
    const exam = async (section: unknown) =>
      fieldsOf(await post(lc, { kind: 'exam', title: 'x', items: [text('a'), { ...text('b'), section }] }));
    expect(await exam('x'.repeat(101))).toEqual({ 'items.1.section': 'activities.validation.sectionTooLong' });
    expect(await exam('a\nb')).toEqual({ 'items.1.section': 'activities.validation.sectionInvalid' });
    expect(await exam('a\u2028b')).toEqual({ 'items.1.section': 'activities.validation.sectionInvalid' });
    expect(await exam(3)).toEqual({ 'items.1.section': 'activities.validation.sectionInvalid' });
    expect(sections(await create(lc, { items: [text('a', { section: '題'.repeat(100) })] }))).toEqual(['題'.repeat(100)]);

    const question = { kind: 'question', items: [{ type: 'text', prompt: 'a', section: ONE }] };
    expect(await fieldsOf(await post(lc, question))).toEqual({ 'items.0.section': 'activities.validation.sectionKind' });
    const res = await post(lc, { ...question, items: [{ type: 'text', prompt: 'a', section: null }] });
    expect(res.status).toBe(201);
    const q = await res.json<Act>();
    const put = await call('PUT', `/activities/${q.id}`, { body: { rev: q.rev, items: question.items }, headers: lc.staffHeaders });
    expect(await fieldsOf(put)).toEqual({ 'items.0.section': 'activities.validation.sectionKind' });
  });

  it('an App that does not know parts keeps them when it saves; one that does replaces them', async () => {
    const lc = await liveCourse(0);
    let a = await create(lc);
    // One question changed, one deleted, one moved up, one added at the end: by content, by place, by neighbour.
    a = await save(lc, a, [text('q0'), text('q1 changed'), text('q2'), text('q3')]);
    expect(sections(a)).toEqual([null, ONE, ONE, TWO]);
    a = await save(lc, a, [text('q0'), text('q2'), text('q3'), text('new')].slice(1));
    expect(sections(a)).toEqual([ONE, TWO, TWO]);
    a = await save(lc, a, [text('q3'), text('q2'), text('new')]);
    expect(sections(a)).toEqual([TWO, ONE, TWO]);
    // Naming it on one question is knowing it: left out of the others is none there.
    a = await save(lc, a, [text('q3'), text('q2', { section: ONE }), text('new')]);
    expect(sections(a)).toEqual([null, ONE, null]);
    a = await save(lc, a, [text('q3', { section: null }), text('q2', { section: null }), text('new', { section: null })]);
    expect(sections(a)).toEqual([null, null, null]);
  });

  it('two questions that ask the same keep their own part', async () => {
    const lc = await liveCourse(0);
    const a = await create(lc, { items: [text('same', { section: ONE }), text('same', { section: TWO })] });
    expect(sections(await save(lc, a, [text('same'), text('same')]))).toEqual([ONE, TWO]);
  });

  it('travels with a duplicate, a copied activity, a copied course and a restore, not with a picked question', async () => {
    const lc = await liveCourse(0);
    const a = await create(lc);
    const want = [null, ONE, ONE, TWO];
    const dup = await call('POST', `/activities/${a.id}/duplicate`, { headers: lc.staffHeaders });
    expect(sections(await dup.json<Act>())).toEqual(want);

    const dst = await (await call('POST', '/courses', { body: { title: 'Target' }, headers: lc.staffHeaders })).json<{ id: string }>();
    const copied = await call('POST', `/courses/${dst.id}/copy-activities`, {
      headers: lc.staffHeaders,
      body: { source_course_id: lc.cid, activity_ids: [a.id] },
    });
    const [copy] = (await copied.json<{ results: { id: string }[] }>()).results;
    expect(sections(await get(`/activities/${copy?.id ?? ''}`, lc.staffHeaders))).toEqual(want);

    const course = await call('POST', `/courses/${dst.id}/copy`, {
      headers: { ...lc.staffHeaders, 'Idempotency-Key': crypto.randomUUID() },
      body: { title: 'Next term' },
    });
    expect(course.status, await course.clone().text()).toBe(201);
    const { id: course_id } = (await course.json<{ course: { id: string } }>()).course;
    const list = await get<{ results: { id: string }[] }>(`/courses/${course_id}/activities`, lc.staffHeaders);
    expect(sections(await get(`/activities/${list.results[0]?.id ?? ''}`, lc.staffHeaders))).toEqual(want);

    expect((await call('DELETE', `/activities/${a.id}`, { headers: lc.staffHeaders })).status).toBe(204);
    const back = await call('POST', `/activities/${a.id}/restore`, { headers: lc.staffHeaders });
    expect(sections(await back.json<Act>())).toEqual(want);

    const picked = await call('POST', `/courses/${dst.id}/question-picks`, {
      headers: lc.staffHeaders,
      body: { source_course_id: lc.cid, item_ids: [a.items[1]?.id] },
    });
    expect(picked.status, await picked.clone().text()).toBe(200);
    expect(await picked.text()).not.toContain(ONE);
  });
});

describe('parts while an exam runs', () => {
  it('reach the paper, the live copy (also one rebuilt from the database), my answers and the review; each part keeps its place', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const h = await bearer(s);
    const items = [
      ...Array.from({ length: 6 }, (_, k) => text(`a${k}`, { section: ONE })),
      ...Array.from({ length: 6 }, (_, k) => text(`b${k}`, { section: TWO })),
    ];
    const settings = { shuffle_items: true, shuffle_options: false };
    const a = await create(lc, { items, exam: settings });
    await playQuestion(lc, a as unknown as Question);
    const paper = await get(`/activities/${a.id}`, h);
    expect(sections(paper)).toEqual(items.map((i) => i.section));
    // The order the answer patterns of the exam are read in (answerPatterns.ts).
    expect(paper.items.map((i) => i.id)).toEqual(examOrder(a.items, paper.order_seed, settings).map((i) => i.id));

    const live = async () =>
      (await get<{ activities: { items: Item[] }[] }>(`/courses/${lc.cid}/live`, h)).activities.flatMap((x) => sections(x));
    expect(await live()).toEqual(items.map((i) => i.section));
    await runInDurableObject(lc.stub, (_i, state) => {
      state.storage.sql.exec(`DELETE FROM live_units WHERE unit_id = ?`, a.id);
    });
    unwrap(await lc.stub.settle({ courseId: lc.cid, unitId: a.id, kind: 'activity' }));
    await get(`/activities/${a.id}`, h);
    expect(await live()).toEqual(items.map((i) => i.section));

    await handIn(a, s);
    await settle(lc, a.id);
    expect(sections(await get(`/activities/${a.id}`, h))).toEqual(items.map((i) => i.section));
    const review = await get<{ activity: Act }>(`/activities/${a.id}/review`, lc.staffHeaders);
    expect(sections(review.activity)).toEqual(items.map((i) => i.section));
  });

  it('are withheld with the questions: before a paper, of items drawn for others, and after an exam that shows the score only', async () => {
    const lc = await liveCourse(2);
    const [s = lc.teacher, late = lc.teacher] = lc.students;
    const h = await bearer(s);
    const hidden = async (path: string, who: Record<string, string>) => {
      const res = await call('GET', path, { headers: who });
      expect(res.status).toBe(200);
      const body = await res.text();
      expect(body).not.toContain(ONE);
      expect(body).not.toContain(TWO);
    };
    const q = await create(lc, { exam: { review: 'score' } });
    await playQuestion(lc, q as unknown as Question);
    // Someone without a paper: neither the entry page nor the live copy tells.
    await hidden(`/activities/${q.id}/exam-entry`, await bearer(late));
    await hidden(`/courses/${lc.cid}/live`, await bearer(late));
    const { socket } = await connect(lc, late);
    socket?.send('hello', {});
    const hello = JSON.stringify(await socket?.next('snapshot'));
    socket?.ws.close();
    expect(hello).toContain(q.id);
    expect(hello).not.toContain(ONE);
    await handIn(await get(`/activities/${q.id}`, h), s);
    await hidden(`/activities/${q.id}`, h);
    await hidden(`/courses/${lc.cid}/live`, h);
    await settle(lc, q.id);
    await hidden(`/activities/${q.id}`, h);
    await hidden(`/activities/${q.id}/my-response`, h);

    // One question of two is drawn, each the only one of its part.
    const drawn = await create(lc, {
      items: [text('d1', { draw_group: 'a', section: ONE }), text('d2', { draw_group: 'a', section: TWO })],
      exam: { draw_groups: [{ key: 'a', pick: 1 }] },
    });
    await playQuestion(lc, drawn as unknown as Question);
    const mine = await get(`/activities/${drawn.id}`, h);
    expect(mine.items).toHaveLength(1);
    const other = mine.items[0]?.section === ONE ? TWO : ONE;
    expect(JSON.stringify(mine)).not.toContain(other);
    expect(await (await call('GET', `/courses/${lc.cid}/live`, { headers: h })).text()).not.toContain(other);
  });
});
