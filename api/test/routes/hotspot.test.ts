/**
 * P1-5 image hotspot (SDD §22.53.2): the regions are the key (hidden until reveal), scoring is the server's, the
 * distribution is anonymous, and an App that does not know the type is told to update.
 */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { hitsRegion } from '../../src/durable-objects/live/policies/questionTypes';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { answer, createQuestion, drainAlarms, liveCourse, playQuestion, uploadFile, type LiveCourse, type Question } from '../helpers/live';

const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0]);
const SPEC = { aspect: 0.5, tolerance: 0.02, regions: [{ shape: 'circle', x: 0.25, y: 0.5, r: 0.1 }] };
const HIT = { point: { x: 0.25, y: 0.5 } };
const MISS = { point: { x: 0.9, y: 0.1 } };

type Item = { id: string; type: string; hotspot?: unknown; media_file_id: string | null };
type Activity = Question & { items: Item[] };

const image = (lc: LiveCourse) => uploadFile(lc, lc.teacher, 'item_media', PNG, 'image/png', 'map.png');
const send = (s: TestUser, q: Question, a: unknown) => answer(s, q, a as { text: string });
const get = async (aid: string, u: TestUser, headers: Record<string, string> = {}) =>
  call('GET', `/activities/${aid}`, { headers: { ...(await bearer(u)), ...headers } });
const knows = { 'X-UniCou-Item-Types': 'hotspot,numeric' };

async function hotspotQuestion(lc: LiveCourse, over: Record<string, unknown> = {}, item: Record<string, unknown> = {}) {
  return (await createQuestion(lc, over, {
    type: 'hotspot',
    prompt: 'Where is the heart?',
    options: [],
    media_file_id: await image(lc),
    hotspot: SPEC,
    ...item,
  })) as Activity;
}

const fieldsOf = async (lc: LiveCourse, body: unknown) =>
  (
    await (
      await call('POST', `/courses/${lc.cid}/activities`, { body: body as Record<string, unknown>, headers: lc.staffHeaders })
    ).json<{ error?: { fields?: Record<string, string> } }>()
  ).error?.fields;

async function settle(lc: LiveCourse, q: { id: string }) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
}

describe('hit test (pure)', () => {
  it('measures both directions in image widths, with the tolerance around the edge', () => {
    const circle = { shape: 'circle', x: 0.5, y: 0.5, r: 0.1 } as const;
    // The image is twice as wide as tall: 0.2 of the height is 0.1 of the width.
    expect(hitsRegion(circle, { x: 0.5, y: 0.7 }, 0.5, 0)).toBe(true);
    expect(hitsRegion(circle, { x: 0.5, y: 0.71 }, 0.5, 0)).toBe(false);
    expect(hitsRegion(circle, { x: 0.61, y: 0.5 }, 0.5, 0)).toBe(false);
    expect(hitsRegion(circle, { x: 0.61, y: 0.5 }, 0.5, 0.02)).toBe(true);
    const rect = { shape: 'rect', x: 0.1, y: 0.2, w: 0.3, h: 0.4 } as const;
    expect(hitsRegion(rect, { x: 0.1, y: 0.2 }, 1, 0)).toBe(true);
    expect(hitsRegion(rect, { x: 0.4, y: 0.6 }, 1, 0)).toBe(true);
    expect(hitsRegion(rect, { x: 0.42, y: 0.6 }, 1, 0)).toBe(false);
    expect(hitsRegion(rect, { x: 0.42, y: 0.6 }, 1, 0.02)).toBe(true);
    // A corner is measured diagonally, not as a bigger rectangle.
    expect(hitsRegion(rect, { x: 0.42, y: 0.62 }, 1, 0.02)).toBe(false);
  });
});

describe('the editor', () => {
  it('stores the type beside the legacy column, and checks what it needs', async () => {
    const lc = await liveCourse(0);
    const q = await hotspotQuestion(lc);
    expect(q.items[0]).toMatchObject({ type: 'hotspot', hotspot: SPEC });
    const row = await env.UNICOU_DB.prepare(`SELECT type, ext_type FROM activity_items WHERE id = ?`).bind(q.items[0]?.id).first();
    expect(row).toEqual({ type: 'text', ext_type: 'hotspot' });
    const list = await (
      await call('GET', `/courses/${lc.cid}/activities`, { headers: lc.staffHeaders })
    ).json<{
      results: { item_type: string }[];
    }>();
    expect(list.results[0]?.item_type).toBe('hotspot');

    const base = { type: 'hotspot', prompt: 'x' };
    expect(await fieldsOf(lc, { items: [{ ...base, hotspot: SPEC }] })).toMatchObject({
      'items.0.media_file_id': 'activities.validation.hotspotImageRequired',
    });
    expect(await fieldsOf(lc, { kind: 'exam', title: 'T', items: [{ ...base, points: 1, media_file_id: await image(lc) }] })).toMatchObject(
      {
        'items.0.hotspot': 'exam.validation.hotspotKeyRequired',
      },
    );
    expect(await fieldsOf(lc, { items: [{ type: 'text', prompt: 'x', hotspot: SPEC }] })).toMatchObject({
      'items.0.hotspot': 'activities.validation.hotspotType',
    });
    expect(
      await fieldsOf(lc, { items: [{ ...base, hotspot: { ...SPEC, regions: [{ shape: 'circle', x: 2, y: 0, r: 0.1 }] } }] }),
    ).toBeDefined();
  });

  it('keeps the regions through duplicate and course copy', async () => {
    const lc = await liveCourse(0);
    const q = await hotspotQuestion(lc);
    const dup = await (await call('POST', `/activities/${q.id}/duplicate`, { headers: lc.staffHeaders })).json<Activity>();
    expect(dup.items[0]).toMatchObject({ type: 'hotspot', hotspot: SPEC });

    const copied = await call('POST', `/courses/${lc.cid}/copy`, {
      headers: { ...lc.staffHeaders, 'Idempotency-Key': crypto.randomUUID() },
      body: { title: 'Next term' },
    });
    expect(copied.status).toBe(201);
    const { course } = await copied.json<{ course: { id: string } }>();
    const { results } = await env.UNICOU_DB.prepare(
      `SELECT i.ext_type, i.spec_json, i.media_file_id FROM activity_items i JOIN activities a ON a.id = i.activity_id WHERE a.course_id = ?`,
    )
      .bind(course.id)
      .all<{ ext_type: string; spec_json: string; media_file_id: string }>();
    expect(results).toHaveLength(2);
    expect(results.every((r) => r.ext_type === 'hotspot' && (JSON.parse(r.spec_json) as typeof SPEC).regions.length === 1)).toBe(true);
    // The picture is the copy's own file.
    expect(results.map((r) => r.media_file_id)).not.toContain(q.items[0]?.media_file_id);
  });
});

describe('live', () => {
  it('hides the regions until reveal, marks taps, and shows where people tapped', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await hotspotQuestion(lc);
    await playQuestion(lc, q);

    const before = await (await get(q.id, s1, knows)).text();
    expect(before).not.toContain('regions');
    const snapshot = await (await call('GET', `/courses/${lc.cid}/live`, { headers: await bearer(s1) })).text();
    expect(snapshot).toContain('"hotspot"'); // the type
    expect(snapshot).not.toContain('regions');

    // An App without the type sends what its text box holds.
    expect(await errCode(await send(s1, q, { text: 'left' }))).toBe('exam.errAppUpdateRequired');
    expect(await errCode(await send(s1, q, { options: [crypto.randomUUID()] }))).toBe('live.errInvalidAnswer');
    expect((await send(s1, q, { point: { x: 1.2, y: 0 } })).status).toBe(400);
    expect((await send(s1, q, HIT)).status).toBe(200);
    expect((await send(s2, q, MISS)).status).toBe(200);

    const reveal = await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    expect(reveal.status).toBe(200);
    await settle(lc, q);
    const after = await (await get(q.id, s1, knows)).json<Activity>();
    expect(after.items[0]?.hotspot).toEqual(SPEC);

    const { results } = await env.UNICOU_DB.prepare(`SELECT user_id, is_correct, answer_json FROM responses WHERE activity_id = ?`)
      .bind(q.id)
      .all<{ user_id: string; is_correct: number; answer_json: string }>();
    expect(Object.fromEntries(results.map((r) => [r.user_id, r.is_correct]))).toEqual({ [s1.id]: 1, [s2.id]: 0 });

    const { stats } = await (
      await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders })
    ).json<{
      stats: { items: { points: number[][]; correct_count: number }[] };
    }>();
    expect(stats.items[0]).toMatchObject({
      points: [
        [0.25, 0.5],
        [0.9, 0.1],
      ],
      correct_count: 1,
    });
  });
});

describe('exam', () => {
  it('needs an App that knows the type, is scored by the server, and exports readably', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const media = await image(lc);
    const res = await call('POST', `/courses/${lc.cid}/activities`, {
      headers: lc.staffHeaders,
      body: {
        kind: 'exam',
        title: 'Anatomy',
        items: [{ type: 'hotspot', prompt: 'Heart', points: 5, media_file_id: media, hotspot: SPEC }],
      },
    });
    expect(res.status).toBe(201);
    const q = await res.json<Activity>();
    await playQuestion(lc, q);

    const old = await get(q.id, s1);
    expect(old.status).toBe(426);
    expect(await errCode(old)).toBe('exam.errAppUpdateRequired');
    const paper = await (await get(q.id, s1, knows)).text();
    expect(paper).not.toContain('regions');

    const handIn = async (s: TestUser, a: unknown) =>
      call('POST', `/activities/${q.id}/submission`, {
        body: { answers: [{ item_id: q.items[0]?.id, answer: a }] },
        headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
      });
    expect((await handIn(s1, HIT)).status).toBe(200);
    expect((await handIn(s2, MISS)).status).toBe(200);
    await settle(lc, q);

    const { results } = await env.UNICOU_DB.prepare(`SELECT user_id, status, total_score FROM submissions WHERE activity_id = ?`)
      .bind(q.id)
      .all<{ user_id: string; status: string; total_score: number }>();
    expect(Object.fromEntries(results.map((r) => [r.user_id, [r.status, r.total_score]]))).toEqual({
      [s1.id]: ['graded', 5],
      [s2.id]: ['graded', 0],
    });

    // Closed but not revealed: still no key, here or in the download of my data.
    const mine = await (await call('POST', '/me/data-export', { headers: await bearer(s1) })).text();
    expect(mine).not.toContain('regions');
    expect(mine).toContain('"point"');

    const analysis = await (
      await call('GET', `/activities/${q.id}/item-analysis`, { headers: lc.staffHeaders })
    ).json<{
      items: { type: string; status: string }[];
    }>();
    expect(analysis.items[0]?.type).toBe('hotspot');
    expect(analysis.items[0]?.status).not.toBe('not_scored');
  });
});
