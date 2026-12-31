import { d1 } from '../pg';
/** SDD §22.51.3: slides with live questions — the flag, the limits, who may read a page, and the page binding. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { purgeSlides } from '../../src/services/slides/slides';
import { app } from '../../src/app';
import { API, call, errCode, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { liveCourse, type LiveCourse } from '../helpers/live';

const WEBP = new Uint8Array([0x52, 0x49, 0x46, 0x46, 4, 0, 0, 0, 0x57, 0x45, 0x42, 0x50, 1, 2, 3, 4]);
const pages = (n: number, size: number = WEBP.length) => Array.from({ length: n }, () => ({ content_type: 'image/webp', size }));
const deckBody = (n = 2, size?: number) => ({ title: '第三週', rights_confirmed: true, pages: pages(n, size) });

const create = (lc: LiveCourse, body: unknown = deckBody()) =>
  call('POST', `/courses/${lc.cid}/slides`, { body, headers: lc.staffHeaders });

async function put(lc: LiveCourse, deck: string, page: number, bytes: Uint8Array = WEBP, type = 'image/webp') {
  return app.request(
    `${API}/api/v1/courses/${lc.cid}/slides/${deck}/pages/${page}`,
    { method: 'PUT', headers: { ...lc.staffHeaders, 'Content-Type': type }, body: bytes },
    testEnv(),
  );
}

async function ready(lc: LiveCourse): Promise<string> {
  const { id } = await (await create(lc)).json<{ id: string }>();
  expect((await put(lc, id, 1)).status).toBe(201);
  expect(await (await put(lc, id, 2)).json()).toEqual({ page: 2, ready: true });
  return id;
}

interface Deck {
  pages: { page: number; url: string }[];
  questions: { page: number; activity_id: string; status: string }[];
}

const get = (lc: LiveCourse, id: string) => call('GET', `/courses/${lc.cid}/slides/${id}`, { headers: lc.staffHeaders });

describe('slides', () => {
  it('upload, present through signed URLs, ask on a page, delete', async () => {
    const lc = await liveCourse(1);
    const id = await ready(lc);
    const deck = await (await get(lc, id)).json<Deck>();
    expect(deck.pages).toHaveLength(2);

    const url = (deck.pages[1]?.url ?? '').replace('/api/v1', '');
    const image = await call('GET', url);
    expect(image.status).toBe(200);
    expect(new Uint8Array(await image.arrayBuffer())).toEqual(WEBP);
    expect(image.headers.get('Content-Security-Policy')).toBe('sandbox');
    // Someone else signed in cannot use the teacher's link.
    expect((await call('GET', url, { headers: await bearer(lc.students[0] as { id: string }) })).status).not.toBe(200);
    // The signature is for one page.
    expect((await call('GET', url.replace(`/${id}/2?`, `/${id}/1?`))).status).not.toBe(200);
    expect((await call('GET', `/slides/pages/${id}/1?t=nonsense`)).status).not.toBe(200);

    const asked = await call('POST', `/courses/${lc.cid}/slides/${id}/pages/2/questions`, {
      body: { type: 'single' },
      headers: lc.staffHeaders,
    });
    expect(asked.status).toBe(201);
    const activity = await asked.json<{ id: string; status: string; kind: string }>();
    expect(activity).toMatchObject({ kind: 'quick', status: 'open' });
    expect((await (await get(lc, id)).json<Deck>()).questions).toEqual([
      expect.objectContaining({ page: 2, activity_id: activity.id, status: 'open' }),
    ]);

    const gone = await call('DELETE', `/courses/${lc.cid}/slides/${id}`, { headers: lc.staffHeaders });
    expect(gone.status).toBe(204);
    expect(await env.UNICOU_R2_FILES.get(`slides/${lc.cid}/${id}/1`)).toBeNull();
    expect((await call('GET', url)).status).not.toBe(200);
    // The question stays in the bank.
    expect((await call('GET', `/activities/${activity.id}`, { headers: lc.staffHeaders })).status).toBe(200);
  });

  it('students get none of it', async () => {
    const lc = await liveCourse(1);
    const id = await ready(lc);
    const headers = await bearer(lc.students[0] as { id: string });
    expect((await call('GET', `/courses/${lc.cid}/slides`, { headers })).status).toBe(403);
    expect((await call('GET', `/courses/${lc.cid}/slides/${id}`, { headers })).status).toBe(403);
  });

  it('a student sees the page their question was asked on, and only that one, only while they may see it', async () => {
    const lc = await liveCourse(2);
    const other = await liveCourse(1);
    const id = await ready(lc);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const h = await bearer(s1);
    const key = crypto.randomUUID();
    const askPage2 = () =>
      call('POST', `/courses/${lc.cid}/slides/${id}/pages/2/questions`, {
        body: { type: 'single' },
        headers: { ...lc.staffHeaders, 'Idempotency-Key': key },
      });
    const activity = await (await askPage2()).json<{ id: string }>();
    expect((await askPage2()).status).toBe(200);
    const slide = async (aid = activity.id, headers = h, over?: Record<string, string>) =>
      call('GET', `/activities/${aid}/slide`, { headers, ...(over ? { env: testEnv(over) } : {}) });
    const urlOf = async (aid = activity.id) => (await (await slide(aid)).json<{ url: string | null }>()).url;

    const url = ((await urlOf()) ?? '').replace('/api/v1', '');
    expect(url).toMatch(new RegExp(`^/slides/pages/${id}/2\\?t=`));
    expect((await call('GET', url)).status).toBe(200);
    expect((await call('GET', url, { headers: h })).status).toBe(200);
    // Theirs alone, and for that page alone.
    expect((await call('GET', url, { headers: await bearer(s2) })).status).not.toBe(200);
    expect((await call('GET', url.replace(`/${id}/2?`, `/${id}/1?`))).status).not.toBe(200);

    // Staff have the deck; someone outside the course has nothing; neither does a question asked without a page.
    expect((await slide(activity.id, lc.staffHeaders)).status).toBe(403);
    expect((await slide(activity.id, await bearer(other.students[0] as { id: string }))).status).toBe(404);
    const quick = await call('POST', `/courses/${lc.cid}/quick`, { headers: lc.staffHeaders, body: { type: 'single' } });
    expect(await urlOf((await quick.json<{ id: string }>()).id)).toBeNull();
    expect((await slide(activity.id, h, { SLIDES_ENABLED: '0' })).status).toBe(404);

    // Behind Safe Exam Browser: not here.
    await d1
      .prepare(`INSERT INTO seb_settings (activity_id, mode, verify, updated_by, updated_at) VALUES (?, 'required', 'either', ?, 1)`)
      .bind(activity.id, lc.teacher.id)
      .run();
    expect(await urlOf()).toBeNull();
    await d1.prepare(`DELETE FROM seb_settings WHERE activity_id = ?`).bind(activity.id).run();

    // As the question itself: after it closes only where the course keeps closed activities for students.
    const status = (to: string) => d1.prepare(`UPDATE activities SET status = ?, flushed_at = 1 WHERE id = ?`).bind(to, activity.id).run();
    await status('closed');
    expect(await urlOf()).not.toBeNull();
    await d1.prepare(`UPDATE courses SET student_history_enabled = 0 WHERE id = ?`).bind(lc.cid).run();
    expect(await urlOf()).toBeNull();
    await status('ready');
    expect(await urlOf()).toBeNull();
    await status('open');
    expect(await urlOf()).not.toBeNull();

    // The deck deleted: the question stays, without a picture.
    expect((await call('DELETE', `/courses/${lc.cid}/slides/${id}`, { headers: lc.staffHeaders })).status).toBe(204);
    expect(await urlOf()).toBeNull();
    expect((await call('GET', url)).status).not.toBe(200);
  });

  it('hard limits: pages, page size, deck size, rights, course quota; the bytes must match what was declared', async () => {
    const lc = await liveCourse(0);
    expect((await create(lc, deckBody(POLICY.SLIDES_PAGES_MAX + 1))).status).toBe(400);
    expect((await create(lc, deckBody(1, POLICY.SLIDES_PAGE_MAX_BYTES + 1))).status).toBe(400);
    expect((await create(lc, deckBody(21, POLICY.SLIDES_PAGE_MAX_BYTES))).status).toBe(413);
    expect((await create(lc, { ...deckBody(), rights_confirmed: false })).status).toBe(400);
    for (let i = 0; i < 5; i++) expect((await create(lc, deckBody(20, POLICY.SLIDES_PAGE_MAX_BYTES))).status).toBe(201);
    const full = await create(lc);
    expect(await errCode(full)).toBe('slides.errQuota');

    const other = await liveCourse(0);
    const { id } = await (await create(other)).json<{ id: string }>();
    expect((await put(other, id, 1, new Uint8Array(WEBP.length + 1))).status).toBe(413);
    expect((await put(other, id, 1, new Uint8Array(WEBP.length))).status).not.toBe(201);
    expect((await put(other, id, 3)).status).toBe(404);
    // Not presentable until every page is there.
    expect((await get(other, id)).status).toBe(404);
  });

  it('half-finished uploads and decks of deleted courses are purged', async () => {
    const lc = await liveCourse(0);
    const done = await ready(lc);
    const { id: half } = await (await create(lc)).json<{ id: string }>();
    await d1.prepare(`UPDATE slide_decks SET created_at = 1 WHERE id = ?`).bind(half).run();
    await purgeSlides(testEnv());
    const left = await d1.prepare(`SELECT id FROM slide_decks WHERE course_id = ?`).bind(lc.cid).all<{ id: string }>();
    expect(left.results.map((r) => r.id)).toEqual([done]);
    await d1.prepare(`UPDATE courses SET deleted_at = 1 WHERE id = ?`).bind(lc.cid).run();
    await purgeSlides(testEnv());
    expect(await env.UNICOU_R2_FILES.get(`slides/${lc.cid}/${done}/1`)).toBeNull();
  });

  it('switched off (the default): every slides route is 404, config says so, and answering still works', async () => {
    const lc = await liveCourse(1);
    const id = await ready(lc);
    const url = ((await (await get(lc, id)).json<Deck>()).pages[0]?.url ?? '').replace('/api/v1', '');
    const off = testEnv({ SLIDES_ENABLED: '0' });
    const opts = { headers: lc.staffHeaders, env: off };
    expect(await (await call('GET', '/config', { env: off })).json()).toMatchObject({ slides_enabled: false });
    expect((await call('GET', `/courses/${lc.cid}/slides`, opts)).status).toBe(404);
    expect((await call('GET', `/courses/${lc.cid}/slides/${id}`, opts)).status).toBe(404);
    expect((await call('POST', `/courses/${lc.cid}/slides`, { ...opts, body: deckBody() })).status).toBe(404);
    expect((await call('GET', url, { env: off })).status).toBe(404);

    const quick = await call('POST', `/courses/${lc.cid}/quick`, { ...opts, body: { type: 'single' } });
    expect(quick.status).toBe(201);
    const q = await quick.json<{ id: string; items: { id: string; options: { id: string }[] }[] }>();
    const answer = await call('POST', `/activities/${q.id}/responses`, {
      env: off,
      headers: { ...(await bearer(lc.students[0] as { id: string })), 'Idempotency-Key': crypto.randomUUID() },
      body: { item_id: q.items[0]?.id, answer: { options: [q.items[0]?.options[0]?.id] } },
    });
    expect(answer.status).toBe(200);
  });
});
