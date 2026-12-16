/**
 * P1-31 ordering questions (SDD §22.59): the correct order is the key (hidden until reveal, and the shuffled cards say
 * nothing about it), answers are never marked or scored, the diagnosis is worked out once answering stops, and exams,
 * corrections and QTI refuse or report the type.
 */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import {
  checkOrder,
  diagnoseOrdering,
  kendallDistance,
  shownCards,
  storedOrdering,
  type OrderingSpec,
} from '../../src/durable-objects/live/policies/ordering';
import { assertOrderingEnabled } from '../../src/services/activities/ordering';
import { answerCell } from '../../src/services/exports/generators';
import { call, errCode } from '../helpers/app';
import { bearer, createCourse, type TestUser } from '../helpers/fixtures';
import { answer, connect, createQuestion, drainAlarms, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';

const TEXTS = ['Boil water', 'Add pasta', 'Add salt', 'Drain', 'Serve'];
const DRAFT = { steps: TEXTS.map((text) => ({ text })), interchangeable: [1, 2] };

/** A spec with readable ids: a–e in the correct order, b and c interchangeable. */
const SPEC: OrderingSpec = {
  steps: ['a', 'b', 'c', 'd', 'e'].map((id) => ({ id, text: id.toUpperCase() })),
  interchangeable: [1, 2],
  shown: ['d', 'a', 'e', 'c', 'b'],
};
const given = (order: string, unsure?: string) => JSON.stringify({ order: order.split(''), ...(unsure ? { unsure } : {}) });

type Item = { id: string; type: string; cards: { id: string; text: string }[]; ordering?: OrderingSpec };
type Activity = Question & { items: Item[] };
type Diagnosis = ReturnType<typeof diagnoseOrdering>;

const send = (s: TestUser, q: Question, a: unknown) => answer(s, q, a as { text: string });
const get = async (aid: string, u: TestUser) => call('GET', `/activities/${aid}`, { headers: await bearer(u) });

const question = async (lc: LiveCourse, over: Record<string, unknown> = {}, ordering: unknown = DRAFT) =>
  (await createQuestion(lc, over, { type: 'ordering', prompt: 'Cook pasta', options: [], ordering })) as Activity;

const create = (lc: LiveCourse, body: Record<string, unknown>) =>
  call('POST', `/courses/${lc.cid}/activities`, { body, headers: lc.staffHeaders });
const fieldsOf = async (lc: LiveCourse, body: Record<string, unknown>) =>
  (await (await create(lc, body)).json<{ error?: { fields?: Record<string, string> } }>()).error?.fields;

async function settle(lc: LiveCourse, q: { id: string }) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
}

const statsOf = async (aid: string, headers: Record<string, string>) =>
  (
    await (
      await call('GET', `/activities/${aid}/stats`, { headers })
    ).json<{ stats: { answered_count: number; items: { ordering?: Diagnosis; correct_count: number | null }[] } }>()
  ).stats;

/** The ids of the item's steps by their text, as staff read them. */
const idsByText = (q: Activity) => new Map((q.items[0]?.cards ?? []).map((c) => [c.text, c.id]));
/** `['Boil water', …]` → ids. */
const orderOf = (q: Activity, texts: string[]) => texts.map((t) => idsByText(q).get(t) as string);

describe('ordering (pure)', () => {
  it('gives random ids and a shuffled first view that is never already correct', () => {
    for (let i = 0; i < 200; i++) {
      const s = storedOrdering({ steps: TEXTS.slice(0, 4).map((text) => ({ id: 'mine', text })), interchangeable: [0, 1, 2] });
      expect(new Set(s.steps.map((x) => x.id)).size).toBe(4);
      expect(s.steps.map((x) => x.id)).not.toContain('mine');
      expect([...s.shown].sort()).toEqual(s.steps.map((x) => x.id).sort());
      // Accepted orders are those ending with the fourth step.
      expect(s.shown[3]).not.toBe(s.steps[3]?.id);
    }
    expect(shownCards(SPEC).map((c) => c.id)).toEqual(SPEC.shown);
  });

  it('accepts only every step exactly once', () => {
    expect(checkOrder(SPEC, { order: ['e', 'd', 'c', 'b', 'a'], unsure: 'c' })).toEqual({ order: ['e', 'd', 'c', 'b', 'a'], unsure: 'c' });
    expect(checkOrder(SPEC, { order: ['a', 'b', 'c', 'd'] })).toBeNull();
    expect(checkOrder(SPEC, { order: ['a', 'b', 'c', 'd', 'd'] })).toBeNull();
    expect(checkOrder(SPEC, { order: ['a', 'b', 'c', 'd', 'x'] })).toBeNull();
    expect(checkOrder(SPEC, { order: ['a', 'b', 'c', 'd', 'e'], unsure: 'x' })).toBeNull();
  });

  it('never counts the interchangeable steps against each other', () => {
    expect(kendallDistance(SPEC, 'abcde'.split(''))).toBe(0);
    expect(kendallDistance(SPEC, 'acbde'.split(''))).toBe(0);
    expect(kendallDistance(SPEC, 'bacde'.split(''))).toBe(1);
    expect(kendallDistance(SPEC, 'abdce'.split(''))).toBe(1);
    // All pairs wrong: 10 minus the one inside the group.
    expect(kendallDistance(SPEC, 'edcba'.split(''))).toBe(9);
    expect(kendallDistance({ ...SPEC, interchangeable: [] }, 'acbde'.split(''))).toBe(1);
  });

  it('diagnoses a class: reversed neighbours, places, distances, doubts and a partial-credit preview', () => {
    const d = diagnoseOrdering(SPEC, [
      given('abcde'),
      given('acbde', 'b'), // also correct
      given('abced', 'e'), // e before d
      given('abced'),
      given('bacde', 'b'), // b before a
      given('edcba'),
    ]);
    expect(d.count).toBe(6);
    expect(d.distance).toEqual({ zero: 2, one_two: 3, three_plus: 1 });
    expect(d.reversed_pairs).toEqual([
      { first_id: 'd', second_id: 'e', count: 3 },
      { first_id: 'a', second_id: 'b', count: 2 },
      { first_id: 'a', second_id: 'c', count: 1 },
    ]);
    // b and c are never listed as a pair, and either of their two places counts.
    expect(d.steps).toEqual([
      { id: 'a', correct_count: 4, unsure_count: 0 },
      { id: 'b', correct_count: 4, unsure_count: 2 },
      { id: 'c', correct_count: 6, unsure_count: 0 },
      { id: 'd', correct_count: 3, unsure_count: 0 },
      { id: 'e', correct_count: 3, unsure_count: 1 },
    ]);
    expect(d.partial_credit_avg).toBeCloseTo((1 + 1 + 8 / 9 + 8 / 9 + 8 / 9 + 0) / 6, 3);
    expect(diagnoseOrdering(SPEC, [])).toMatchObject({ count: 0, reversed_pairs: [], partial_credit_avg: null });
  });

  it('exports readably', () => {
    const labels = new Map([
      ['a', 'Boil'],
      ['b', 'Salt'],
    ]);
    expect(answerCell(given('ba', 'a'), labels)).toBe('Salt → Boil（最不確定：Boil）');
  });
});

describe('the editor', () => {
  it('stores the type in its own column and checks the steps', async () => {
    const lc = await liveCourse(0);
    const q = await question(lc);
    const item = q.items[0] as Item;
    expect(item.type).toBe('ordering');
    expect(item.ordering?.steps.map((s) => s.text)).toEqual(TEXTS);
    expect(item.ordering?.interchangeable).toEqual([1, 2]);
    expect(item.cards.map((c) => c.id)).toEqual(item.ordering?.shown);
    const row = await env.UNICOU_DB.prepare(`SELECT type, ext_type, ext_kind FROM activity_items WHERE id = ?`).bind(item.id).first();
    expect(row).toEqual({ type: 'text', ext_type: null, ext_kind: 'ordering' });
    const list = await (
      await call('GET', `/courses/${lc.cid}/activities`, { headers: lc.staffHeaders })
    ).json<{ results: { item_type: string }[] }>();
    expect(list.results[0]?.item_type).toBe('ordering');

    const bad = (ordering: unknown) => fieldsOf(lc, { items: [{ type: 'ordering', prompt: 'x', ordering }] });
    const steps = (n: number) => Array.from({ length: n }, (_, i) => ({ text: `s${i}` }));
    expect(Object.values((await bad({ steps: steps(3) })) ?? {})).toContain('activities.validation.orderingStepCount');
    expect(Object.values((await bad({ steps: steps(7) })) ?? {})).toContain('activities.validation.orderingStepCount');
    expect(Object.values((await bad({ steps: [...steps(3), { text: 's0' }] })) ?? {})).toContain('activities.validation.orderingDuplicate');
    expect(Object.values((await bad({ steps: [...steps(3), { text: ' ' }] })) ?? {})).toContain('activities.validation.orderingStep');
    for (const interchangeable of [[1], [0, 2], [0, 1, 2, 3], [3, 4], [1, 1]])
      expect(Object.values((await bad({ steps: steps(4), interchangeable })) ?? {})).toContain(
        'activities.validation.orderingInterchangeable',
      );
    expect(await fieldsOf(lc, { items: [{ type: 'ordering', prompt: 'x' }] })).toMatchObject({
      'items.0.ordering': 'activities.validation.orderingRequired',
    });
    // A draft too: an older App's editor sends the type back without the steps, which would wipe them.
    expect(await fieldsOf(lc, { status: 'draft', items: [{ type: 'ordering', prompt: 'x' }] })).toMatchObject({
      'items.0.ordering': 'activities.validation.orderingRequired',
    });
    expect(await fieldsOf(lc, { status: 'draft', items: [{ type: 'ordering', prompt: 'x', ordering: null }] })).toMatchObject({
      'items.0.ordering': 'activities.validation.orderingRequired',
    });
    expect(await fieldsOf(lc, { items: [{ type: 'text', prompt: 'x', ordering: DRAFT }] })).toMatchObject({
      'items.0.ordering': 'activities.validation.orderingType',
    });
    // The longest allowed definition fits the column.
    const long = { steps: Array.from({ length: 6 }, (_, i) => ({ text: `${i}${'字'.repeat(199)}` })), interchangeable: [0, 1] };
    expect((await create(lc, { items: [{ type: 'ordering', prompt: 'x', ordering: long }] })).status).toBe(201);
  });

  it('keeps the steps through duplicate, course copy and an editor round trip', async () => {
    const lc = await liveCourse(0);
    const q = await question(lc);
    const dup = await (await call('POST', `/activities/${q.id}/duplicate`, { headers: lc.staffHeaders })).json<Activity>();
    expect(dup.items[0]?.ordering?.steps.map((s) => s.text)).toEqual(TEXTS);

    const read = await (await get(q.id, lc.teacher)).json<Activity & { rev: number }>();
    const saved = await call('PUT', `/activities/${q.id}`, {
      headers: lc.staffHeaders,
      body: { rev: read.rev, items: [{ type: 'ordering', prompt: 'Cook pasta', options: [], ordering: read.items[0]?.ordering }] },
    });
    expect(saved.status).toBe(200);

    const copied = await call('POST', `/courses/${lc.cid}/copy`, {
      headers: { ...lc.staffHeaders, 'Idempotency-Key': crypto.randomUUID() },
      body: { title: 'Next term' },
    });
    expect(copied.status).toBe(201);
    const { course } = await copied.json<{ course: { id: string } }>();
    const { results } = await env.UNICOU_DB.prepare(
      `SELECT i.ext_kind, i.spec_json FROM activity_items i JOIN activities a ON a.id = i.activity_id WHERE a.course_id = ?`,
    )
      .bind(course.id)
      .all<{ ext_kind: string; spec_json: string }>();
    expect(results).toHaveLength(2);
    expect(results.every((r) => r.ext_kind === 'ordering' && (JSON.parse(r.spec_json) as OrderingSpec).steps.length === 5)).toBe(true);
  });

  it('is behind ORDERING_ENABLED', () => {
    const off = { ...env, ORDERING_ENABLED: '0' };
    expect(() => {
      assertOrderingEnabled(off, [{ type: 'single' }, { type: 'ordering' }]);
    }).toThrow();
    expect(() => {
      assertOrderingEnabled(off, [{ type: 'single' }]);
    }).not.toThrow();
    expect(() => {
      assertOrderingEnabled(env, [{ type: 'ordering' }]);
    }).not.toThrow();
  });
});

describe('live', () => {
  it('shows only shuffled cards, takes orders without marking them, diagnoses after close, and can run again', async () => {
    const lc = await liveCourse(3);
    const [s1 = lc.teacher, s2 = lc.teacher, s3 = lc.teacher] = lc.students;
    const q = await question(lc);
    await playQuestion(lc, q);

    const mineBefore = await (await get(q.id, s1)).json<Activity>();
    const snapshot = await (await call('GET', `/courses/${lc.cid}/live`, { headers: await bearer(s1) })).text();
    for (const body of [JSON.stringify(mineBefore), snapshot]) {
      expect(body).toContain('"cards"');
      expect(body).not.toContain('"steps"');
      expect(body).not.toContain('interchangeable');
      expect(body).not.toContain('shown"');
    }
    expect(mineBefore.items[0]?.cards).toEqual(q.items[0]?.cards);
    expect(mineBefore.items[0]?.ordering).toBeUndefined();

    const right = orderOf(q, TEXTS);
    const swapped = orderOf(q, ['Boil water', 'Add pasta', 'Add salt', 'Serve', 'Drain']);
    // An App without the type sends what its text box holds.
    expect(await errCode(await send(s1, q, { text: 'boil' }))).toBe('exam.errAppUpdateRequired');
    expect(await errCode(await send(s1, q, { order: right.slice(1) }))).toBe('live.errInvalidAnswer');
    expect(await errCode(await send(s1, q, { order: [...right.slice(1), right[1]] }))).toBe('live.errInvalidAnswer');
    expect(await errCode(await send(s1, q, { options: [crypto.randomUUID()] }))).toBe('live.errInvalidAnswer');
    expect((await send(s1, q, { order: right, unsure: right[2] })).status).toBe(200);
    expect((await send(s2, q, { order: swapped })).status).toBe(200);
    expect((await send(s3, q, { order: swapped, unsure: swapped[3] })).status).toBe(200);

    // While it is open there is no diagnosis, only counts.
    const live = await statsOf(q.id, lc.staffHeaders);
    expect(live.answered_count).toBe(3);
    expect(live.items[0]?.ordering).toBeUndefined();

    // Closing: answers sent within the grace still arrive, so there is no diagnosis yet.
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    const closing = await (await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders })).json<{ phase: string }>();
    expect(closing.phase).toBe('closing');
    expect((await statsOf(q.id, lc.staffHeaders)).items[0]?.ordering).toBeUndefined();
    await drainAlarms(lc.stub);
    // Not revealed: no key and no class results for a student.
    expect(JSON.stringify(await (await get(q.id, s1)).json())).not.toContain('"steps"');
    expect(await errCode(await call('GET', `/activities/${q.id}/stats`, { headers: await bearer(s1) }))).toBe('live.errNotRevealed');

    const closed = await statsOf(q.id, lc.staffHeaders);
    expect(closed.items[0]?.correct_count).toBeNull();
    expect(closed.items[0]?.ordering).toMatchObject({
      count: 3,
      distance: { zero: 1, one_two: 2, three_plus: 0 },
      reversed_pairs: [{ first_id: right[3], second_id: right[4], count: 2 }],
    });
    const { results } = await env.UNICOU_DB.prepare(`SELECT is_correct, score FROM responses WHERE activity_id = ?`).bind(q.id).all();
    expect(results).toEqual(Array.from({ length: 3 }, () => ({ is_correct: null, score: null })));
    const review = await (await call('GET', `/activities/${q.id}/review`, { headers: lc.staffHeaders })).text();
    expect(review).toContain('reversed_pairs');

    const reveal = await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    expect(reveal.status).toBe(200);
    const after = await (await get(q.id, s1)).json<Activity>();
    expect(after.items[0]?.ordering?.steps.map((s) => s.text)).toEqual(TEXTS);
    expect((await statsOf(q.id, await bearer(s1))).items[0]?.ordering?.count).toBe(3);

    const mine = await (await call('POST', '/me/data-export', { headers: await bearer(s1) })).text();
    expect(mine).toContain('"order"');

    // 同題重排: a new run of the same question starts without the key.
    expect((await call('POST', `/activities/${q.id}/reset`, { headers: lc.staffHeaders, body: {} })).status).toBe(200);
    expect((await call('POST', `/activities/${q.id}/open`, { headers: lc.staffHeaders, body: {} })).status).toBe(200);
    const again = await (await get(q.id, s1)).json<Activity>();
    expect(again.items[0]?.ordering).toBeUndefined();
    expect((await send(s1, q, { order: right })).status).toBe(200);
  });
});

describe('live socket', () => {
  it('a reveal while open sends the order only to students who have answered', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const waiting = (await connect(lc, s2)).socket;
    waiting?.send('hello', {});
    await waiting?.next('snapshot');
    const done = (await connect(lc, s1)).socket;
    done?.send('hello', {});
    await done?.next('snapshot');
    const q = await question(lc);
    await playQuestion(lc, q);
    expect((await send(s1, q, { order: orderOf(q, TEXTS) })).status).toBe(200);

    const reveal = await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    expect(reveal.status).toBe(200);
    const notYet = JSON.stringify((await waiting?.next('activity.updated'))?.data);
    expect(notYet).toContain('"cards"');
    expect(notYet).not.toContain('"steps"');
    expect(notYet).not.toContain('interchangeable');
    expect(JSON.stringify((await done?.next('activity.updated'))?.data)).toContain('"steps"');
  });
});

describe('paths that do not take it', () => {
  it('refuses it on an exam paper, ready or draft, and when picking questions', async () => {
    const lc = await liveCourse(0);
    const items = [{ type: 'ordering', prompt: 'x', points: 5, ordering: DRAFT }];
    for (const status of ['ready', 'draft'])
      expect(await fieldsOf(lc, { kind: 'exam', title: 'T', status, items })).toMatchObject({
        'items.0.type': 'exam.validation.orderingNotInExam',
      });
    const q = await question(lc);
    const target = await createCourse(lc.teacher);
    const pick = await call('POST', `/courses/${target}/question-picks`, {
      headers: lc.staffHeaders,
      body: { source_course_id: lc.cid, item_ids: [q.items[0]?.id] },
    });
    expect((await pick.json<{ error: { fields: Record<string, string> } }>()).error.fields).toEqual({
      item_ids: 'exam.validation.orderingNotInExam',
    });
  });

  it('refuses a score correction even for a paper that somehow holds one', async () => {
    const lc = await liveCourse(1);
    const res = await create(lc, {
      kind: 'exam',
      title: 'T',
      items: [{ type: 'text', prompt: 'x', points: 5 }],
    });
    const q = await res.json<Activity>();
    await playQuestion(lc, q);
    await settle(lc, q);
    const spec = JSON.stringify(storedOrdering(DRAFT));
    await env.UNICOU_DB.prepare(`UPDATE activity_items SET ext_kind = 'ordering', spec_json = ? WHERE activity_id = ?`)
      .bind(spec, q.id)
      .run();
    for (const change of [{ op: 'full_credit' }, { op: 'set_key', correct_text: 'x' }]) {
      const preview = await call('POST', `/activities/${q.id}/items/${q.items[0]?.id}/corrections:preview`, {
        headers: lc.staffHeaders,
        body: { change },
      });
      expect(await errCode(preview)).toBe('exam.errCorrectionUnsupported');
    }
  });

  it('lists it as left out of the QTI package', async () => {
    const lc = await liveCourse(0);
    await question(lc);
    await createQuestion(lc);
    const res = await call('GET', `/courses/${lc.cid}/question-exports/qti`, { headers: lc.staffHeaders });
    expect(res.status).toBe(200);
    expect(res.headers.get('X-UniCou-Skipped')).toBe('1');
    expect(res.headers.get('X-UniCou-Exported')).toBe('1');
    await res.arrayBuffer();
  });

  it('says a spreadsheet cannot carry it', async () => {
    const lc = await liveCourse(0);
    const res = await call('POST', `/courses/${lc.cid}/question-imports/preview`, {
      headers: lc.staffHeaders,
      body: { csv: '題型,題目\n排序題,Cook' },
    });
    expect(await res.text()).toContain('qimport.validation.typeNeedsEditor');
  });
});
