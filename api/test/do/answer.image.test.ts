import { d1 } from '../pg';
/**
 * Image answers (T-QST-08, S-LIVE-07; SDD §10.4 rule 6, §13) and item / option images (T-QST-10): an
 * image answer is `{file_id, note}` referencing the student's own committed answer_image upload; it
 * survives a DO restart and settles to D1 as `{"file_id","note"}`; viewers get a short-lived file_url.
 */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';
import {
  answer,
  connect,
  createQuestion,
  d1Activity,
  drainAlarms,
  evictDurableObject,
  liveCourse,
  playQuestion,
  uploadFile,
  type LiveCourse,
  type Question,
} from '../helpers/live';

const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d, 0x49, 0x48, 0x44, 0x52, 1, 2, 3, 4]);
const png = (lc: { cid: string }, user: { id: string }, purpose: string) => uploadFile(lc, user, purpose, PNG, 'image/png', 'a.png');

async function evict(lc: LiveCourse) {
  try {
    await evictDurableObject(lc.stub);
  } catch {
    // not running — equivalent to evicted
  }
}

const imageAnswer = (student: TestUser, q: Question, fileId: string, note?: string) =>
  answer(student, q, { file_id: fileId, ...(note !== undefined ? { note } : {}) } as unknown as { text: string });

async function fields(res: Response): Promise<Record<string, string>> {
  return (await res.clone().json<{ error: { fields?: Record<string, string> } }>()).error.fields ?? {};
}

describe('item and option images (T-QST-10)', () => {
  it('stores media ids on items and options and lets course members download them', async () => {
    const lc = await liveCourse(1);
    const itemImg = await png(lc, lc.teacher, 'item_media');
    const optImg = await png(lc, lc.teacher, 'option_media');
    const q = await createQuestion(
      lc,
      {},
      {
        media_file_id: itemImg,
        options: [
          { label: 'A', media_file_id: optImg },
          { label: 'B', is_correct: true },
        ],
      },
    );
    expect(q.items[0]).toMatchObject({ media_file_id: itemImg, require_image: false });
    expect(q.items[0]?.options[0]).toMatchObject({ media_file_id: optImg });
    expect(q.items[0]?.options[1]).toMatchObject({ media_file_id: null });

    await playQuestion(lc, q);
    const student = lc.students[0] as TestUser;
    const view = await (await call('GET', `/activities/${q.id}`, { headers: await bearer(student) })).json<Question>();
    expect(view.items[0]).toMatchObject({ media_file_id: itemImg });
    const dl = await call('POST', `/uploads/${optImg}/download-url`, { headers: await bearer(student) });
    expect(dl.status).toBe(200);
    expect(await dl.json()).toMatchObject({ expires_in: 60 }); // a drawn item's picture link lives 60 s, not 5 minutes

    // Duplicating keeps the images.
    const dup = await (await call('POST', `/activities/${q.id}/duplicate`, { headers: lc.staffHeaders })).json<Question>();
    expect(dup.items[0]).toMatchObject({ media_file_id: itemImg });
    expect(dup.items[0]?.options[0]).toMatchObject({ media_file_id: optImg });
  });

  it('rejects media that is not a committed upload of this course with the matching purpose', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0] as TestUser;
    const studentImg = await png(lc, student, 'answer_image');
    const optImg = await png(lc, lc.teacher, 'option_media');
    const other = await createUser({ role: 'teacher' });
    const otherCid = await createCourse(other);
    const foreign = await png({ cid: otherCid }, other, 'item_media');
    for (const [media, opt] of [
      [studentImg, null],
      [optImg, null], // option_media used as an item image
      [foreign, null],
      [crypto.randomUUID(), null],
      [null, studentImg],
    ] as const) {
      const res = await call('POST', `/courses/${lc.cid}/activities`, {
        body: {
          items: [{ type: 'single', prompt: 'p', media_file_id: media, options: [{ label: 'A', media_file_id: opt }, { label: 'B' }] }],
        },
        headers: lc.staffHeaders,
      });
      expect(res.status).toBe(400);
      expect(Object.values(await fields(res))).toEqual(['activities.validation.mediaNotUsable']);
    }
  });
});

describe('image answers (T-QST-08, S-LIVE-07)', () => {
  it('validates the item definition', async () => {
    const lc = await liveCourse(0);
    const bad = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { items: [{ type: 'single', prompt: 'p', require_image: true, options: [{ label: 'A' }, { label: 'B' }] }] },
      headers: lc.staffHeaders,
    });
    expect(await fields(bad)).toEqual({ 'items.0.require_image': 'activities.validation.requireImageType' });
    const withOptions = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { items: [{ type: 'image', prompt: 'p', options: [{ label: 'A' }, { label: 'B' }] }] },
      headers: lc.staffHeaders,
    });
    expect(await fields(withOptions)).toEqual({ 'items.0.options': 'activities.validation.textHasNoOptions' });
  });

  it('accepts only the own committed answer_image; settles {file_id, note} across a restart', async () => {
    const lc = await liveCourse(2);
    const [s0, s1] = lc.students as [TestUser, TestUser];
    const q = await createQuestion(lc, {}, { type: 'image', prompt: 'Draw it', options: [] });
    expect(q.items[0]).toMatchObject({ type: 'image', require_image: true });
    await playQuestion(lc, q, { duration_sec: 60 });

    const mine = await png(lc, s0, 'answer_image');
    const theirs = await png(lc, s1, 'answer_image');
    const staffFile = await png(lc, lc.teacher, 'item_media');
    const pending = (
      await (
        await call('POST', '/uploads', {
          body: { purpose: 'answer_image', course_id: lc.cid, content_type: 'image/png', size: PNG.byteLength },
          headers: await bearer(s0),
        })
      ).json<{ file_id: string }>()
    ).file_id;

    const noImage = await answer(s0, q, { text: 'words only' });
    expect(await errCode(noImage)).toBe('live.errInvalidAnswer');
    expect(await fields(noImage)).toEqual({ answer: 'live.validation.imageRequired' });
    for (const f of [theirs, staffFile, pending, crypto.randomUUID()]) {
      const res = await imageAnswer(s0, q, f);
      expect(await errCode(res)).toBe('live.errInvalidAnswer');
      expect(await fields(res)).toEqual({ 'answer.file_id': 'live.validation.imageNotUsable' });
    }
    const tooLong = await imageAnswer(s0, q, mine, 'x'.repeat(1001));
    expect(await fields(tooLong)).toEqual({ 'answer.note': 'live.validation.invalidAnswer' });

    const key = crypto.randomUUID();
    const ok = await answer(s0, q, { file_id: mine, note: '  my sketch ' } as unknown as { text: string }, key);
    expect(ok.status).toBe(200);
    // Idempotent replay.
    const replay = await answer(s0, q, { file_id: mine, note: '  my sketch ' } as unknown as { text: string }, key);
    expect(replay.headers.get('Idempotent-Replayed')).toBe('true');

    await evict(lc);
    const live = await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s0) })
    ).json<{
      source: string;
      results: { answer: { file_id: string; note: string; file_url: string } }[];
    }>();
    expect(live.source).toBe('live');
    expect(live.results[0]?.answer).toMatchObject({ file_id: mine, note: 'my sketch' });

    await drainAlarms(lc.stub);
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', response_count: 1 });
    const row = await d1
      .prepare(`SELECT answer_json, is_correct FROM responses WHERE activity_id = ?`)
      .bind(q.id)
      .first<{ answer_json: string; is_correct: number | null }>();
    expect(row).toEqual({ answer_json: JSON.stringify({ file_id: mine, note: 'my sketch' }), is_correct: null });

    // Viewers get a working, short-lived file_url (student: own answer; staff: answer list).
    const afterSettle = await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s0) })
    ).json<{
      source: string;
      results: { answer: { file_url: string } }[];
    }>();
    expect(afterSettle.source).toBe('d1');
    const url = afterSettle.results[0]?.answer.file_url ?? '';
    expect(url).toMatch(/^\/api\/v1\/files\//);
    const file = await call('GET', url.replace('/api/v1', ''));
    expect(file.status).toBe(200);
    expect(file.headers.get('Content-Type')).toBe('image/png');
    const list = await (
      await call('GET', `/activities/${q.id}/responses`, { headers: lc.staffHeaders })
    ).json<{
      results: { answer: { file_id: string; file_url: string } }[];
    }>();
    expect(list.results[0]?.answer.file_id).toBe(mine);
    expect(list.results[0]?.answer.file_url).toMatch(/^\/api\/v1\/files\//);
  });

  it('a text item with require_image takes the same answer; a plain text item refuses one', async () => {
    const lc = await liveCourse(1);
    const s0 = lc.students[0] as TestUser;
    const req = await createQuestion(lc, {}, { type: 'text', prompt: 'Show work', require_image: true, options: [] });
    const plain = await createQuestion(lc, {}, { type: 'text', prompt: 'Words', options: [] });
    await playQuestion(lc, req);
    await playQuestion(lc, plain);
    const img = await png(lc, s0, 'answer_image');
    expect((await imageAnswer(s0, req, img)).status).toBe(200);
    expect(await fields(await imageAnswer(s0, plain, img))).toEqual({ answer: 'live.validation.invalidAnswer' });
  });

  it('group image answers: teammates see the image, other groups do not; sets take image items', async () => {
    const lc = await liveCourse(3);
    const [s0, s1, s2] = lc.students as [TestUser, TestUser, TestUser];
    await call('POST', `/courses/${lc.cid}/groups`, { body: { user_ids: [s0.id, s1.id] }, headers: lc.staffHeaders });
    await call('POST', `/courses/${lc.cid}/groups`, { body: { user_ids: [s2.id] }, headers: lc.staffHeaders });
    const res = await call('POST', `/courses/${lc.cid}/activities`, {
      body: {
        kind: 'set',
        answer_mode: 'group',
        items: [
          { type: 'image', prompt: 'photo' },
          { type: 'single', prompt: 'pick', options: [{ label: 'A' }, { label: 'B', is_correct: true }] },
        ],
      },
      headers: lc.staffHeaders,
    });
    const set = await res.json<Question>();
    await playQuestion(lc, set, { duration_sec: 60 });

    // WS snapshot exposes the image requirement to students.
    const { socket } = await connect(lc, s1);
    if (socket === null) throw new Error('no socket');
    socket.send('hello', { last_seq: -1 });
    const snap = await socket.next('snapshot');
    const items = (snap.data.activities as { items: Record<string, unknown>[] }[])[0]?.items;
    expect(items?.[0]).toMatchObject({ type: 'image', require_image: true, media_file_id: null });
    socket.ws.close(1000);

    const img = await png(lc, s0, 'answer_image');
    const sub = await call('POST', `/activities/${set.id}/submission`, {
      body: {
        answers: [
          { item_id: set.items[0]?.id, answer: { file_id: img, note: 'ours' } },
          { item_id: set.items[1]?.id, answer: { options: [set.items[1]?.options[1]?.id] } },
        ],
      },
      headers: { ...(await bearer(s0)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(sub.status).toBe(200);
    // Another member's upload is not usable for one's own submission.
    const s1Img = await png(lc, s1, 'answer_image');
    const s2Sub = await call('POST', `/activities/${set.id}/submission`, {
      body: { answers: [{ item_id: set.items[0]?.id, answer: { file_id: s1Img } }] },
      headers: { ...(await bearer(s2)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(await fields(s2Sub)).toEqual({ 'answers.0.answer.file_id': 'live.validation.imageNotUsable' });

    await evict(lc);
    await drainAlarms(lc.stub);
    expect(await d1Activity(set.id)).toMatchObject({ status: 'closed', response_count: 2, submission_count: 1 });

    const teammate = await (
      await call('GET', `/activities/${set.id}/my-response`, { headers: await bearer(s1) })
    ).json<{
      results: { item_id: string; answer: { file_id?: string; file_url?: string } }[];
    }>();
    const imgAnswer = teammate.results.find((r) => r.item_id === set.items[0]?.id)?.answer;
    expect(imgAnswer?.file_id).toBe(img);
    const fetched = await call('GET', (imgAnswer?.file_url ?? '').replace('/api/v1', ''));
    expect(fetched.status).toBe(200);
    // The direct download-url route stays owner/staff only (SDD §13.3); the group view is the way in.
    expect((await call('POST', `/uploads/${img}/download-url`, { headers: await bearer(s1) })).status).toBe(404);
    const other = await (
      await call('GET', `/activities/${set.id}/my-response`, { headers: await bearer(s2) })
    ).json<{
      results: unknown[];
    }>();
    expect(other.results).toEqual([]);
  });
});
