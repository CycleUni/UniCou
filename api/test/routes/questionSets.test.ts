import { d1 } from '../pg';
/**
 * Personal question sets (SDD §22.72): own rows only, caps (two creates at once included), the course import's file checks,
 * progress, copying questions into a course, and what account deletion, export and merging do with them.
 */
import { env } from 'cloudflare:workers';
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { setQueryProbe } from '../../src/db';
import { uuidv7 } from '../../src/lib/ids';
import { POLICY } from '../../src/lib/policy';
import { DAY } from '../../src/lib/time';
import { mergeData } from '../../src/services/accounts/linking';
import { API, call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';

const SETS = '/me/question-sets';
const SINGLE = {
  type: 'single',
  prompt: 'Tallest?',
  options: [
    { label: 'Yushan', is_correct: true },
    { label: 'Xueshan', misconception: 'mixed up' },
  ],
  allow_other: true,
  tags: ['geo'],
  chapter: 'Ch 1',
};
const MULTI = {
  type: 'multi',
  prompt: 'Primes?',
  options: [{ label: '2', is_correct: true }, { label: '3', is_correct: true }, { label: '4' }],
};
const TEXT = { type: 'text', prompt: 'Capital?', correct_text: ' Taipei \n\n Taipei City' };

interface Item {
  id: string;
  type: string;
  prompt: string;
  options: { id: string; label: string; is_correct: boolean; misconception: string | null }[];
  allow_other: boolean;
  correct_text: string | null;
  tags: string[];
  chapter: string | null;
}
interface Meta {
  id: string;
  title: string;
  item_count: number;
  bytes: number;
  rev: number;
  created_at: number;
  updated_at: number;
}
type Full = Meta & { items: Item[]; progress: Record<string, unknown> };
type Headers_ = Record<string, string>;

async function person(role: 'student' | 'teacher' = 'student'): Promise<{ u: TestUser; h: Headers_ }> {
  const u = await createUser({ role });
  return { u, h: await bearer(u) };
}
async function create(h: Headers_, items: unknown[] = [SINGLE, MULTI, TEXT], title = 'Set'): Promise<Meta> {
  const res = await call('POST', SETS, { body: { title, items }, headers: h });
  expect(res.status).toBe(201);
  return res.json<Meta>();
}
const get = async (h: Headers_, id: string) => (await call('GET', `${SETS}/${id}`, { headers: h })).json<Full>();
const list = async (h: Headers_) => (await (await call('GET', SETS, { headers: h })).json<{ sets: Meta[] }>()).sets;
const fields = async (res: Response) => (await res.json<{ error: { fields: Record<string, string> } }>()).error.fields;

async function send(path: string, body: Uint8Array | string, contentType: string, headers: Headers_) {
  const ctx = createExecutionContext();
  const res = await app.request(
    `${API}/api/v1${path}`,
    { method: 'POST', headers: { ...headers, 'Content-Type': contentType }, body },
    testEnv(),
    ctx,
  );
  await waitOnExecutionContext(ctx);
  return res;
}
async function fill(u: TestUser, n: number, bytes = 2) {
  await d1
    .prepare(
      `INSERT INTO question_sets (id, owner_id, title, items_json, item_count, bytes, created_at, updated_at)
       SELECT gen_random_uuid()::text, ?, 'x', '[]', 0, ?::int, now(), now() FROM generate_series(1, ?::int)`,
    )
    .bind(u.id, bytes, n)
    .run();
}

describe('question sets: create, read, edit, delete', () => {
  it('keeps the questions with ids and answers; the list has metadata only', async () => {
    const { h } = await person();
    const made = await create(h);
    expect(made).toMatchObject({ title: 'Set', item_count: 3, rev: 0, skipped: 0 });
    const full = await get(h, made.id);
    expect(full.items.map((i) => i.type)).toEqual(['single', 'multi', 'text']);
    expect(full.items[0]).toEqual({
      id: expect.stringMatching(/^[0-9a-f-]{36}$/) as string,
      type: 'single',
      prompt: 'Tallest?',
      media_file_id: null,
      options: [
        { id: '1', label: 'Yushan', media_file_id: null, is_correct: true, misconception: null },
        { id: '2', label: 'Xueshan', media_file_id: null, is_correct: false, misconception: 'mixed up' },
      ],
      allow_other: true,
      correct_text: null,
      tags: ['geo'],
      chapter: 'Ch 1',
    });
    expect(full.items[2]?.correct_text).toBe('Taipei\nTaipei City');
    expect(full.progress).toEqual({});
    expect(await list(h)).toEqual([
      {
        id: made.id,
        title: 'Set',
        item_count: 3,
        bytes: made.bytes,
        rev: 0,
        created_at: made.created_at,
        updated_at: made.updated_at,
        clear_at: null,
      },
    ]);
    // An empty set can be filled in later.
    expect((await call('POST', SETS, { body: { title: 'Empty' }, headers: h })).status).toBe(201);
  });

  it('refuses questions a course could not play, and text Postgres cannot store does not break it', async () => {
    const { h } = await person();
    const bad = async (item: unknown) => fields(await call('POST', SETS, { body: { title: 'T', items: [item] }, headers: h }));
    expect(await bad({ ...SINGLE, prompt: '  ' })).toEqual({ 'items.0.prompt': 'activities.validation.promptRequired' });
    expect(await bad({ ...SINGLE, options: [{ label: 'a' }] })).toEqual({ 'items.0.options': 'activities.validation.needTwoOptions' });
    expect(await bad({ ...MULTI, type: 'single' })).toEqual({ 'items.0.options': 'activities.validation.singleOneCorrect' });
    expect(await bad({ ...TEXT, options: MULTI.options })).toEqual({ 'items.0.options': 'activities.validation.textHasNoOptions' });
    expect(await bad({ ...MULTI, correct_text: 'x' })).toEqual({ 'items.0.correct_text': 'exam.validation.keyTextOnly' });
    expect(await bad({ ...SINGLE, type: 'numeric' })).toEqual({ 'items.0.type': 'activities.validation.itemType' });
    expect(await bad({ ...SINGLE, media_file_id: uuidv7() })).not.toEqual({});
    const id = uuidv7();
    const twice = await call('POST', SETS, {
      body: {
        title: 'T',
        items: [
          { ...TEXT, id },
          { ...TEXT, id },
        ],
      },
      headers: h,
    });
    expect(await fields(twice)).toEqual({ items: 'qset.validation.duplicateItem' });
    expect(await fields(await call('POST', SETS, { body: { title: ' ' }, headers: h }))).toEqual({ title: 'qset.validation.title' });
    const odd = await create(h, [{ type: 'text', prompt: 'a\u0000b\ud800c', tags: ['\ud800x'] }], 'n\u0000');
    expect((await get(h, odd.id)).items[0]).toMatchObject({ prompt: 'abc', tags: ['x'] });
    expect(odd.title).toBe('n');
  });

  it('edits under rev, keeps the ids it is sent, and takes bodies over the default 64 KB', async () => {
    const { h } = await person();
    const made = await create(h);
    const [a, b] = (await get(h, made.id)).items as [Item, Item];
    const patch = (body: unknown) => call('PATCH', `${SETS}/${made.id}`, { body, headers: h });
    const renamed = await patch({ rev: 0, title: 'New' });
    expect(await renamed.json()).toMatchObject({ title: 'New', rev: 1, item_count: 3 });
    const long = 'x'.repeat(4000);
    const items = [
      b,
      { ...a, options: [...a.options, { label: 'Third' }] },
      ...Array.from({ length: 20 }, () => ({ type: 'text', prompt: long })),
    ];
    const res = await patch({ rev: 1, items });
    expect(res.status).toBe(200);
    const body = await res.json<Meta & { items: Item[] }>();
    expect(body).toMatchObject({ rev: 2, item_count: 22 });
    expect(body.items.slice(0, 2).map((i) => i.id)).toEqual([b.id, a.id]);
    expect(body.items[1]?.options.map((o) => o.id)).toEqual(['1', '2', '3']);
    expect((await get(h, made.id)).items).toEqual(body.items);
    const stale = await patch({ rev: 1, title: 'Late' });
    expect(stale.status).toBe(409);
    expect((await stale.json<{ error: unknown }>()).error).toMatchObject({ code: 'common.errConflict', current_rev: 2 });
    expect((await patch({ rev: 2 })).status).toBe(400);
  });

  it("somebody else's set is 404 on every route and stays as it was", async () => {
    const me = await person('teacher');
    const other = await person('teacher');
    const cid = await createCourse(other.u);
    const made = await create(me.h);
    const item = (await get(me.h, made.id)).items[0] as Item;
    for (const [method, path, body] of [
      ['GET', ''],
      ['PATCH', '', { rev: 0, title: 'x' }],
      ['DELETE', ''],
      ['PUT', '/progress', { items: {} }],
      ['POST', '/add-to-course', { course_id: cid, item_ids: [item.id] }],
    ] as const) {
      const res = await call(method, `${SETS}/${made.id}${path}`, { headers: other.h, ...(body === undefined ? {} : { body }) });
      expect([method, path, res.status]).toEqual([method, path, 404]);
    }
    expect(await list(other.h)).toEqual([]);
    expect(await get(me.h, made.id)).toMatchObject({ title: 'Set', rev: 0 });
    expect((await call('DELETE', `${SETS}/${made.id}`, { headers: me.h })).status).toBe(204);
    expect((await call('GET', `${SETS}/${made.id}`, { headers: me.h })).status).toBe(404);
    expect((await call('GET', SETS)).status).toBe(401);
  });
});

describe('question sets: limits', () => {
  it('two creates at once cannot pass the number of sets', async () => {
    const { u, h } = await person();
    await fill(u, POLICY.QUESTION_SETS_MAX - 1);
    const both = await Promise.all([1, 2, 3].map((n) => call('POST', SETS, { body: { title: `S${n}` }, headers: h })));
    expect(both.map((r) => r.status).sort()).toEqual([201, 409, 409]);
    const refused = both.find((r) => r.status === 409) as Response;
    expect((await refused.json<{ error: unknown }>()).error).toMatchObject({ code: 'qset.errTooMany', max: POLICY.QUESTION_SETS_MAX });
    expect(await list(h)).toHaveLength(POLICY.QUESTION_SETS_MAX);
  });

  describe('all sets together', () => {
    const TOTAL = POLICY.QUESTION_SETS_TOTAL_MAX_BYTES;
    const error = async (res: Response) => (await res.json<{ error: Record<string, unknown> }>()).error;
    const text = (n: number) => [{ type: 'text', prompt: 'x'.repeat(n) }];

    it('refuses a create past the total, and two at once cannot both take the last room', async () => {
      const { u, h } = await person();
      const one = (await create(h, text(1000))).bytes;
      // Room for exactly one more of the same size.
      await fill(u, 1, TOTAL - 2 * one);
      const three = await Promise.all([1, 2, 3].map(() => call('POST', SETS, { body: { title: 'S', items: text(1000) }, headers: h })));
      expect(three.map((r) => r.status).sort()).toEqual([201, 409, 409]);
      expect(await error(three.find((r) => r.status === 409) as Response)).toMatchObject({
        code: 'qset.errStorageFull',
        max_bytes: TOTAL,
        used_bytes: TOTAL,
      });
      expect((await list(h)).reduce((n, s) => n + s.bytes, 0)).toBe(TOTAL);
    });

    it('refuses an edit that grows past the total; not growing is always saved, and the other refusals keep their codes', async () => {
      const { u, h } = await person();
      const made = await create(h, text(1000));
      const patch = (id: string, body: unknown) => call('PATCH', `${SETS}/${id}`, { body, headers: h });
      const { items } = await get(h, made.id);
      const longer = [{ ...items[0], prompt: 'x'.repeat(1001) }];
      await fill(u, 1, TOTAL - made.bytes - 1);
      expect((await patch(made.id, { rev: 0, items: longer })).status).toBe(200); // one byte left: fits exactly
      const grown = [{ ...items[0], prompt: 'x'.repeat(1002) }];
      const full = await patch(made.id, { rev: 1, items: grown });
      expect([full.status, await error(full)]).toEqual([
        409,
        expect.objectContaining({ code: 'qset.errStorageFull', max_bytes: TOTAL, used_bytes: TOTAL }),
      ]);
      expect(await error(await patch(made.id, { rev: 0, items: grown }))).toMatchObject({ code: 'common.errConflict', current_rev: 1 });
      expect((await patch(uuidv7(), { rev: 0, items: grown })).status).toBe(404);
      // Past the total (as after a merge): the same size, a smaller one and a new title are saved; growing is not.
      await fill(u, 1, 1000);
      expect((await patch(made.id, { rev: 1, items: longer })).status).toBe(200);
      expect((await patch(made.id, { rev: 2, items })).status).toBe(200);
      expect((await patch(made.id, { rev: 3, title: 'New' })).status).toBe(200);
      expect(await errCode(await patch(made.id, { rev: 4, items: longer }))).toBe('qset.errStorageFull');
      expect(await get(h, made.id)).toMatchObject({ rev: 4, title: 'New', bytes: made.bytes });
    });

    it('two edits at once cannot both take the last room', async () => {
      const { u, h } = await person();
      const [a, b] = [await create(h, text(1000)), await create(h, text(1000))];
      await fill(u, 1, TOTAL - a.bytes - b.bytes - 500);
      const grow = async (id: string) => {
        const { items } = await get(h, id);
        return { rev: 0, items: [{ ...items[0], prompt: 'x'.repeat(1400) }] };
      };
      const bodies = [await grow(a.id), await grow(b.id)];
      const both = await Promise.all([a, b].map((s, i) => call('PATCH', `${SETS}/${s.id}`, { body: bodies[i], headers: h })));
      expect(both.map((r) => r.status).sort()).toEqual([200, 409]);
    });
  });

  it('caps questions per set and stored bytes, counted in UTF-8', async () => {
    const { h } = await person();
    const many = Array.from({ length: POLICY.QUESTION_SET_ITEMS_MAX + 1 }, () => ({ type: 'text', prompt: 'q' }));
    expect(await fields(await call('POST', SETS, { body: { title: 'T', items: many }, headers: h }))).toEqual({
      items: 'qset.validation.tooManyItems',
    });
    expect((await create(h, many.slice(1))).item_count).toBe(500);
    // 60 × 3,000 characters is 180,000 characters but 540,000 bytes.
    const wide = Array.from({ length: 60 }, () => ({ type: 'text', prompt: '題'.repeat(3000) }));
    const res = await call('POST', SETS, { body: { title: 'T', items: wide }, headers: h });
    expect(res.status).toBe(413);
    expect((await res.json<{ error: unknown }>()).error).toMatchObject({ max_bytes: POLICY.QUESTION_SET_MAX_BYTES });
    const made = await create(h, wide.slice(0, 50));
    expect((await call('PATCH', `${SETS}/${made.id}`, { body: { rev: 0, items: wide }, headers: h })).status).toBe(413);
    expect((await send(`${SETS}/preview`, 'a'.repeat(POLICY.QUESTION_IMPORT_BODY_MAX + 1), 'text/csv', h)).status).toBe(413);
  });

  it('lists and reads with the sign-in read, edits and saves progress in one statement after it', async () => {
    const { h } = await person();
    const made = await create(h);
    const count = async (send_: () => Promise<Response>) => {
      let n = 0;
      setQueryProbe({ query: () => undefined, batch: () => undefined, sent: () => n++ });
      try {
        expect((await send_()).status).toBeLessThan(300);
      } finally {
        setQueryProbe(undefined);
      }
      return n;
    };
    expect(await count(() => call('GET', SETS, { headers: h }))).toBe(1);
    expect(await count(() => call('GET', `${SETS}/${made.id}`, { headers: h }))).toBe(1);
    expect(await count(() => call('PATCH', `${SETS}/${made.id}`, { body: { rev: 0, title: 'x' }, headers: h }))).toBe(2);
    // auth, BEGIN, lock, update, COMMIT
    expect(await count(() => call('PATCH', `${SETS}/${made.id}`, { body: { rev: 1, items: [TEXT] }, headers: h }))).toBe(5);
    expect(await count(() => call('PUT', `${SETS}/${made.id}/progress`, { body: { items: {} }, headers: h }))).toBe(2);
    expect(await count(() => call('POST', `${SETS}/preview`, { body: { csv: 'type,prompt\ntext,Q' }, headers: h }))).toBe(1);
    // auth, BEGIN, lock, insert, COMMIT
    expect(await count(() => call('POST', SETS, { body: { title: 'x' }, headers: h }))).toBe(5);
  });
});

describe('question sets: file import', () => {
  const GOOD = '題型,題目,選項1,選項2,正解,開放其他,章節,標籤,迷思2\nsingle,最高？,玉山,雪山,1,是,第一章,地理,記錯\n問答,心得？,,,,,,,';

  it('a student gets the template, previews it and imports it', async () => {
    const { h } = await person();
    const t = await call('GET', `${SETS}/template?format=xlsx&lang=zh`, { headers: h });
    expect(t.status).toBe(200);
    const bytes = new Uint8Array(await t.arrayBuffer());
    const p = await send(`${SETS}/preview`, bytes, 'application/octet-stream', h);
    expect(await p.json()).toMatchObject({ format: 'sheet', total: 4, valid_count: 4, error_count: 0, new_folders: [] });
    expect(await list(h)).toEqual([]);
    const res = await send(`${SETS}?title=${encodeURIComponent('範本')}`, bytes, 'application/octet-stream', h);
    expect(res.status).toBe(201);
    const made = await res.json<Meta>();
    expect(made).toMatchObject({ title: '範本', item_count: 4 });
    const csv = await call('POST', SETS, { body: { title: 'csv', csv: GOOD }, headers: h });
    const full = await get(h, (await csv.json<Meta>()).id);
    expect(full.items[0]).toMatchObject({ allow_other: true, chapter: '第一章', tags: ['地理'] });
    expect(full.items[0]?.options[1]).toEqual({ id: '2', label: '雪山', media_file_id: null, is_correct: false, misconception: '記錯' });
  });

  it('reports bad rows as the course import does and writes nothing', async () => {
    const { h } = await person();
    const csv = '題型,題目,選項1,選項2,正解\nsingle,Q,a,b,9\nnumeric,Q,,,\ntext,dup,,,\ntext,dup,,,';
    const p = await (
      await call('POST', `${SETS}/preview`, { body: { csv }, headers: h })
    ).json<{
      error_count: number;
      rows: { errors: unknown[]; checks: unknown[] }[];
    }>();
    expect(p.error_count).toBe(2);
    expect(p.rows[0]?.errors).toEqual([{ field: 'correct', message: 'qimport.validation.correctInvalid' }]);
    expect(p.rows[3]?.checks).toEqual([{ code: 'duplicateInFile', detail: '4' }]);
    const res = await send(`${SETS}?title=x`, csv, 'text/csv', h);
    expect(res.status).toBe(422);
    expect((await res.json<{ error: unknown }>()).error).toMatchObject({
      code: 'qimport.errInvalidRows',
      errors: [
        { row: 2, field: 'correct', message: 'qimport.validation.correctInvalid' },
        { row: 3, field: 'type', message: 'qimport.validation.typeNeedsEditor' },
      ],
    });
    expect(await errCode(await send(`${SETS}?title=x`, 'a,b\n1,2', 'text/csv', h))).toBe('qimport.errNoHeader');
    expect(await fields(await send(SETS, GOOD, 'text/csv', h))).toEqual({ title: 'qset.validation.title' });
    expect((await send(`${SETS}?title=x`, 'x', 'image/png', h)).status).toBe(415);
    expect(await list(h)).toEqual([]);
  });

  it('a file over the stored size is refused by the preview already', async () => {
    const { h } = await person();
    const big = ['type,prompt', ...Array.from({ length: 60 }, () => `text,${'題'.repeat(3000)}`)].join('\n');
    expect((await send(`${SETS}/preview`, big, 'text/csv', h)).status).toBe(413);
    expect((await send(`${SETS}?title=x`, big, 'text/csv', h)).status).toBe(413);
  });

  it('an imported set can be sent back as it was read, long QTI 1.2 class numbers included', async () => {
    const { h } = await person();
    const n = '1234567890123456';
    const xml = `<questestinterop><item ident="WM_ITEM1" title="Q" xmlns:wm="http://www.sun.net.tw/WisdomMaster">
      <presentation><flow><material><mattext>Q?</mattext></material><response_lid ident="R" rcardinality="Single"><render_choice>
        <response_label ident="A"><flow_mat><material><mattext>a</mattext></material></flow_mat></response_label>
        <response_label ident="B"><flow_mat><material><mattext>b</mattext></material></flow_mat></response_label>
      </render_choice></response_lid></flow></presentation>
      <resprocessing><respcondition><conditionvar><varequal respident="R">A</varequal></conditionvar></respcondition></resprocessing>
      <wm:class>${['version', 'volume', 'chapter', 'paragraph', 'section'].map((k) => `<wm:${k}>${n}</wm:${k}>`).join('')}</wm:class>
    </item></questestinterop>`;
    const res = await send(`${SETS}?title=wm`, xml, 'application/xml', h);
    expect(res.status).toBe(201);
    const { id } = await res.json<Meta>();
    const { items } = await get(h, id);
    expect(items[0]?.chapter).toHaveLength(50);
    expect(items[0]?.tags[0]).toHaveLength(POLICY.TAG_MAX_CHARS);
    const back = await call('PATCH', `${SETS}/${id}`, { body: { rev: 0, items }, headers: h });
    expect((await back.json<{ items: Item[] }>()).items).toEqual(items);
  });

  it('an Idempotency-Key returns the first set for the same file and refuses another file or title', async () => {
    const { h } = await person();
    const headers = { ...h, 'Idempotency-Key': crypto.randomUUID() };
    const first = await send(`${SETS}?title=a`, GOOD, 'text/csv', headers);
    const again = await send(`${SETS}?title=a`, GOOD, 'text/csv', headers);
    expect(again.headers.get('Idempotent-Replayed')).toBe('true');
    expect(await again.json()).toEqual(await first.json());
    const otherFile = await send(`${SETS}?title=a`, `${GOOD}\ntext,more,,,,,,,`, 'text/csv', headers);
    expect([otherFile.status, await errCode(otherFile)]).toEqual([422, 'common.errIdempotencyMismatch']);
    expect((await send(`${SETS}?title=b`, GOOD, 'text/csv', headers)).status).toBe(422);
    expect(await list(h)).toHaveLength(1);
  });
});

describe('question sets: progress', () => {
  it('is replaced as a whole, leaves rev alone and drops questions no longer in the set', async () => {
    const { h } = await person();
    const made = await create(h);
    const [a, b] = (await get(h, made.id)).items as [Item, Item];
    const at = Date.now();
    const put = (items: unknown) => call('PUT', `${SETS}/${made.id}/progress`, { body: { items }, headers: h });
    const ra = { last_correct: false, wrong_count: 2, at };
    const rb = { last_correct: true, wrong_count: 0, at };
    expect((await put({ [a.id]: ra, [b.id]: rb, [uuidv7()]: rb })).status).toBe(204);
    expect(await get(h, made.id)).toMatchObject({ rev: 0, progress: { [a.id]: ra, [b.id]: rb } });
    expect((await call('PATCH', `${SETS}/${made.id}`, { body: { rev: 0, items: [b] }, headers: h })).status).toBe(200);
    expect((await get(h, made.id)).progress).toEqual({ [b.id]: rb });
    expect((await put({})).status).toBe(204);
    expect((await get(h, made.id)).progress).toEqual({});
  });

  it('refuses malformed, future and oversized results', async () => {
    const { h } = await person();
    const made = await create(h);
    const at = Date.now();
    const ok = { last_correct: true, wrong_count: 0, at };
    for (const items of [
      { nope: ok },
      { [uuidv7()]: { ...ok, wrong_count: -1 } },
      { [uuidv7()]: { ...ok, wrong_count: 10_000 } },
      { [uuidv7()]: { ...ok, at: at + 2 * DAY } },
      { [uuidv7()]: { ...ok, answer: 'x' } },
      { [uuidv7()]: { last_correct: 1, wrong_count: 0, at } },
      Object.fromEntries(Array.from({ length: POLICY.QUESTION_SET_ITEMS_MAX + 1 }, () => [uuidv7(), ok])),
    ])
      expect((await call('PUT', `${SETS}/${made.id}/progress`, { body: { items }, headers: h })).status).toBe(400);
    const full = Object.fromEntries(Array.from({ length: POLICY.QUESTION_SET_ITEMS_MAX }, () => [uuidv7(), { ...ok, wrong_count: 9999 }]));
    expect((await call('PUT', `${SETS}/${made.id}/progress`, { body: { items: full }, headers: h })).status).toBe(204);
  });
});

describe('question sets: practice history', () => {
  const round = (at: number, more: object = {}) => ({
    id: crypto.randomUUID(),
    at,
    scored: 10,
    right: 7,
    only_wrong: false,
    ...more,
  });
  async function practised() {
    const { h } = await person();
    const made = await create(h);
    const path = `${SETS}/${made.id}/progress`;
    const save = async (body: object) => (await call('PUT', path, { body: { items: {}, ...body }, headers: h })).status;
    const history = async () => ((await get(h, made.id)) as unknown as { history: Record<string, unknown>[] }).history;
    return { h, made, save, history };
  }

  it('gets each round once, newest first; a save without rounds leaves it alone', async () => {
    const { save, history } = await practised();
    expect(await history()).toEqual([]);
    const at = Date.now();
    const [first, second] = [round(at - 1000), round(at, { only_wrong: true })];
    expect(await save({ sessions: [first] })).toBe(204);
    // Sent again with the next round, as after a failure, and changed: what is there stays.
    expect(await save({ sessions: [{ ...first, id: first.id.toUpperCase(), right: 1 }, second] })).toBe(204);
    const both = [
      { ...second, via: 'app' },
      { ...first, via: 'app' },
    ];
    expect(await history()).toEqual(both);
    expect(await save({})).toBe(204);
    expect(await history()).toEqual(both);
    expect(await save({ forget_sessions: [first.id] })).toBe(204);
    expect(await history()).toEqual([both[0]]);
  });

  it('keeps the rounds of two devices saving at once, and only the newest ones', async () => {
    const { save, history } = await practised();
    const at = Date.now();
    const saves = Array.from({ length: 6 }, (_, i) => save({ sessions: Array.from({ length: 20 }, (_x, j) => round(at - i * 20 - j)) }));
    expect(await Promise.all(saves)).toEqual(Array(6).fill(204));
    expect((await history()).map((r) => r.at)).toEqual(Array.from({ length: POLICY.QUESTION_SET_HISTORY_MAX }, (_, i) => at - i));
  });

  it('refuses rounds that cannot be', async () => {
    const { save, history } = await practised();
    const at = Date.now();
    const ok = round(at);
    for (const sessions of [
      [round(at, { right: 11 })],
      [round(at, { scored: 0, right: 0 })],
      [round(at, { scored: POLICY.QUESTION_SET_ITEMS_MAX + 1 })],
      [round(at + 2 * DAY)],
      [round(at, { id: 'x' })],
      [round(at, { via: 'mcp' })],
      [ok, ok],
      Array.from({ length: POLICY.QUESTION_SET_ROUNDS_PER_SAVE + 1 }, () => round(at)),
    ])
      expect(await save({ sessions })).toBe(400);
    expect(await history()).toEqual([]);
  });

  it('goes to nobody else: not behind the share link, nor into a copy', async () => {
    const { h, made, save } = await practised();
    expect(await save({ sessions: [round(Date.now())] })).toBe(204);
    const { token } = await (await call('POST', `${SETS}/${made.id}/share`, { headers: h, body: {} })).json<{ token: string }>();
    const other = await person();
    const open = await call('POST', '/shared-question-sets/open', { headers: other.h, body: { token } });
    expect(open.status).toBe(200);
    expect(await open.json()).not.toHaveProperty('history');
    const saved = await call('POST', '/shared-question-sets/save', { headers: other.h, body: { token } });
    expect(saved.status).toBe(201);
    const copy = await saved.json<{ id: string }>();
    expect(await get(other.h, copy.id)).toMatchObject({ progress: {}, history: [] });
  });
});

describe('question sets: add to a course', () => {
  async function teaching() {
    const t = await person('teacher');
    const cid = await createCourse(t.u);
    const made = await create(t.h);
    return { ...t, cid, made, items: (await get(t.h, made.id)).items };
  }
  const bank = async (cid: string) =>
    (await d1.prepare('SELECT COUNT(*) AS n FROM activities WHERE course_id = ?').bind(cid).first<{ n: number }>())?.n;

  it('copies the chosen questions, everything the bank can hold included, in the set’s order', async () => {
    const x = await teaching();
    const folder = await (await call('POST', `/courses/${x.cid}/folders`, { body: { name: 'F' }, headers: x.h })).json<{ id: string }>();
    const res = await call('POST', `${SETS}/${x.made.id}/add-to-course`, {
      body: { course_id: x.cid, item_ids: [x.items[2]?.id, x.items[0]?.id], folder_id: folder.id },
      headers: x.h,
    });
    expect(res.status).toBe(201);
    const out = await res.json<{ activity_ids: string[] }>();
    expect(out).toEqual({ created: 2, activity_ids: [expect.any(String), expect.any(String)], status: 'ready', text_keys_dropped: 1 });
    const a = await (await call('GET', `/activities/${out.activity_ids[0]}`, { headers: x.h })).json<{ items: unknown[] }>();
    expect(a).toMatchObject({
      kind: 'question',
      title: 'Tallest?',
      status: 'ready',
      folder_id: folder.id,
      tags: ['geo'],
      items: [
        {
          type: 'single',
          allow_other: true,
          options: [
            { label: 'Yushan', is_correct: true },
            { label: 'Xueshan', is_correct: false, misconception: 'mixed up' },
          ],
        },
      ],
    });
    // It is a copy: the set stays as it was, and draft is possible.
    expect(await get(x.h, x.made.id)).toMatchObject({ rev: 0, item_count: 3 });
    const draft = await call('POST', `${SETS}/${x.made.id}/add-to-course`, {
      body: { course_id: x.cid, item_ids: [x.items[1]?.id], status: 'draft' },
      headers: x.h,
    });
    expect(await draft.json()).toMatchObject({ created: 1, status: 'draft', text_keys_dropped: 0 });
  });

  it('is bound by the course’s number of questions, all or nothing (SDD §22.73)', async () => {
    const x = await teaching();
    const policy = POLICY as unknown as Record<string, number>;
    const max = policy.COURSE_ACTIVITIES_MAX as number;
    policy.COURSE_ACTIVITIES_MAX = 2;
    try {
      const ids = x.items.map((i) => i.id);
      const add = (item_ids: string[]) =>
        call('POST', `${SETS}/${x.made.id}/add-to-course`, { body: { course_id: x.cid, item_ids }, headers: x.h });
      const refused = await add(ids);
      expect([refused.status, await refused.json()]).toEqual([
        409,
        { error: { code: 'common.errLimitReached', what: 'activities', max: 2 } },
      ]);
      expect(await bank(x.cid)).toBe(0);
      expect((await add(ids.slice(0, 2))).status).toBe(201);
    } finally {
      policy.COURSE_ACTIVITIES_MAX = max;
    }
  });

  it('is for staff of that active course only', async () => {
    const x = await teaching();
    const other = await createCourse(await createUser({ role: 'teacher' }));
    const add = (h: Headers_, set: Meta, item: string, cid: string, extra = {}) =>
      call('POST', `${SETS}/${set.id}/add-to-course`, { body: { course_id: cid, item_ids: [item], ...extra }, headers: h });
    const first = x.items[0]?.id as string;
    expect((await add(x.h, x.made, first, other)).status).toBe(404);
    const s = await person();
    await addMember(x.cid, s.u, 'student');
    const own = await create(s.h);
    const ownItem = (await get(s.h, own.id)).items[0]?.id as string;
    expect((await add(s.h, own, ownItem, x.cid)).status).toBe(403);
    const ta = await person();
    await addMember(x.cid, ta.u, 'ta');
    const tas = await create(ta.h);
    expect((await add(ta.h, tas, (await get(ta.h, tas.id)).items[0]?.id as string, x.cid)).status).toBe(201);

    expect(await fields(await add(x.h, x.made, uuidv7(), x.cid))).toEqual({ item_ids: 'qset.validation.itemIds' });
    expect(await fields(await add(x.h, x.made, first, x.cid, { folder_id: uuidv7() }))).toEqual({
      folder_id: 'activities.validation.folderNotFound',
    });
    expect((await call('POST', `/courses/${x.cid}/archive`, { headers: x.h })).status).toBeLessThan(300);
    const archived = await add(x.h, x.made, first, x.cid);
    expect([archived.status, await errCode(archived)]).toEqual([409, 'courses.errArchived']);
    expect(await bank(x.cid)).toBe(1);
  });

  it('a resend with the same Idempotency-Key adds nothing; 200 questions take the statements of one', async () => {
    const x = await teaching();
    const big = await create(
      x.h,
      Array.from({ length: POLICY.QUESTION_IMPORT_MAX_ROWS }, (_, i) => ({ ...SINGLE, prompt: `Q${i}` })),
    );
    const ids = (await get(x.h, big.id)).items.map((i) => i.id);
    const headers = { ...x.h, 'Idempotency-Key': crypto.randomUUID() };
    const go = (item_ids: string[]) => call('POST', `${SETS}/${big.id}/add-to-course`, { body: { course_id: x.cid, item_ids }, headers });
    let sent = 0;
    setQueryProbe({ query: () => undefined, batch: () => undefined, sent: () => sent++ });
    const first = await go(ids).finally(() => {
      setQueryProbe(undefined);
    });
    expect(first.status).toBe(201);
    // auth, course role, claim, set + folder, one write (activities, items, options, audit), stored answer
    expect(sent).toBe(6);
    const again = await go(ids);
    expect(again.headers.get('Idempotent-Replayed')).toBe('true');
    expect(await again.json()).toEqual(await first.json());
    expect(await bank(x.cid)).toBe(POLICY.QUESTION_IMPORT_MAX_ROWS);
    expect((await go(ids.slice(1))).status).toBe(422);
  });
});

describe('question sets: account', () => {
  const owned = async (u: TestUser) =>
    (await d1.prepare('SELECT COUNT(*) AS n FROM question_sets WHERE owner_id = ?').bind(u.id).first<{ n: number }>())?.n;

  it('are exported whole to their owner only, and erased with the account', async () => {
    const me = await person();
    const other = await person();
    const made = await create(me.h);
    await create(other.h, [{ type: 'text', prompt: 'NOT MINE' }]);
    const full = await get(me.h, made.id);
    const progress = { [full.items[0]?.id as string]: { last_correct: true, wrong_count: 1, at: 5 } };
    await call('PUT', `${SETS}/${made.id}/progress`, { body: { items: progress }, headers: me.h });
    const text = await (await call('POST', '/me/data-export', { headers: me.h })).text();
    expect((JSON.parse(text) as { question_sets: unknown }).question_sets).toEqual([
      {
        title: 'Set',
        created_at: made.created_at,
        updated_at: made.updated_at,
        last_viewed_at: expect.any(Number) as number,
        clear_notified_at: null,
        questions: full.items,
        progress,
        practice_history: null,
        shared: false,
      },
    ]);
    expect(text).not.toContain('NOT MINE');
    expect((await call('DELETE', '/me', { headers: me.h })).status).toBe(204);
    expect([await owned(me.u), await owned(other.u)]).toEqual([0, 1]);
  });

  it('move to the account that stays when two are merged, past the limit if need be', async () => {
    const keep = await person();
    const drop = await person();
    await fill(keep.u, POLICY.QUESTION_SETS_MAX);
    const made = await create(drop.h);
    await mergeData(env, keep.u.id, drop.u.id, {});
    expect([await owned(keep.u), await owned(drop.u)]).toEqual([POLICY.QUESTION_SETS_MAX + 1, 0]);
    expect((await get(keep.h, made.id)).item_count).toBe(3);
    expect(await errCode(await call('POST', SETS, { body: { title: 'x' }, headers: keep.h }))).toBe('qset.errTooMany');
  });

  it('a merge past the total size keeps every set; only additions are refused', async () => {
    const keep = await person();
    const drop = await person();
    await fill(keep.u, 1, POLICY.QUESTION_SETS_TOTAL_MAX_BYTES);
    await fill(drop.u, 1, POLICY.QUESTION_SETS_TOTAL_MAX_BYTES);
    await mergeData(env, keep.u.id, drop.u.id, {});
    const sets = await list(keep.h);
    expect(sets.map((s) => s.bytes)).toEqual([POLICY.QUESTION_SETS_TOTAL_MAX_BYTES, POLICY.QUESTION_SETS_TOTAL_MAX_BYTES]);
    expect(await errCode(await call('POST', SETS, { body: { title: 'x' }, headers: keep.h }))).toBe('qset.errStorageFull');
    const [first] = sets as [Meta];
    expect((await call('PATCH', `${SETS}/${first.id}`, { body: { rev: 0, items: [TEXT] }, headers: keep.h })).status).toBe(200);
  });
});
