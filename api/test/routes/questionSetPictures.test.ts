import { d1 } from '../pg';
/**
 * Pictures in personal question sets (SDD §22.95): whose files a set may show, limits, adding and removing questions without the
 * rest, who can load a picture, copies that are really copies, and that nothing in use is ever cleaned up.
 */
import { env } from 'cloudflare:workers';
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { strToU8, zipSync } from 'fflate';
import postgres from 'postgres';
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import type { Env } from '../../src/env';
import { uuidv7 } from '../../src/lib/ids';
import { POLICY } from '../../src/lib/policy';
import { DAY } from '../../src/lib/time';
import { mergeData } from '../../src/services/accounts/linking';
import { cleanupFiles, dropPendingFiles } from '../../src/services/files/uploads';
import { API, call, errCode, testEnv } from '../helpers/app';
import { bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';

const SETS = '/me/question-sets';
const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 73, 72, 68, 82, 1, 2, 3, 4]);

type H = Record<string, string>;
interface Person {
  u: TestUser;
  h: H;
}
interface Item {
  id: string;
  prompt: string;
  media_file_id: string | null;
  options: { id: string; label: string; media_file_id: string | null }[];
}
interface Pictures {
  expires_in: number;
  urls: Record<string, string>;
}
interface Full {
  pictures: Pictures;
  id: string;
  rev: number;
  bytes: number;
  item_count: number;
  items: Item[];
  item_ids: string[];
  progress: Record<string, unknown>;
}
interface FileRow {
  id: string;
  owner_id: string;
  course_id: string | null;
  purpose: string;
  r2_key: string;
  status: string;
  original_name: string | null;
  committed_at: number | null;
}

async function person(role: 'student' | 'teacher' = 'student'): Promise<Person> {
  const u = await createUser({ role });
  return { u, h: await bearer(u) };
}
/** A stored picture, as an upload leaves it. */
async function picture(u: TestUser, over: { purpose?: string; course?: string; status?: string; age?: number; size?: number } = {}) {
  const id = uuidv7();
  const key = `u/${u.id}/set_media/${id}`;
  const status = over.status ?? 'committed';
  const at = Date.now() - (over.age ?? 0);
  await d1
    .prepare(
      `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, original_name, status, created_at, committed_at)
       VALUES (?, ?, ?, ?, ?, 'image/png', ?, 'me.png', ?, ?, ?)`,
    )
    .bind(
      id,
      u.id,
      over.course ?? null,
      over.purpose ?? 'set_media',
      key,
      over.size ?? PNG.byteLength,
      status,
      at,
      status === 'pending' ? null : at,
    )
    .run();
  await env.UNICOU_R2_FILES.put(key, PNG);
  return id;
}
const row = (id: string) => d1.prepare('SELECT * FROM files WHERE id = ?').bind(id).first<FileRow>();
const filesOf = async (u: TestUser) =>
  (await d1.prepare('SELECT * FROM files WHERE owner_id = ? ORDER BY id').bind(u.id).all<FileRow>()).results;
const stored = async (key: string) => (await env.UNICOU_R2_FILES.head(key)) !== null;
const objectsOf = async (u: TestUser) => (await env.UNICOU_R2_FILES.list({ prefix: `u/${u.id}/` })).objects.length;
const age = (id: string, ms: number) =>
  d1
    .prepare('UPDATE files SET committed_at = ? WHERE id = ?')
    .bind(Date.now() - ms, id)
    .run();

const single = (item: string | null, option: string | null = null) => ({
  type: 'single',
  prompt: 'Which?',
  media_file_id: item,
  options: [
    { label: 'a', is_correct: true },
    { label: 'b', media_file_id: option },
  ],
});
const text = (prompt = 'Q') => ({ type: 'text', prompt });
const post = (h: H, items: unknown[], title = 'S') => call('POST', SETS, { headers: h, body: { title, items } });
async function create(h: H, items: unknown[]): Promise<Full> {
  const res = await post(h, items);
  expect(res.status).toBe(201);
  return res.json<Full>();
}
const get = async (h: H, id: string) => (await call('GET', `${SETS}/${id}`, { headers: h })).json<Full>();
const count = async (h: H) => (await (await call('GET', SETS, { headers: h })).json<{ sets: unknown[] }>()).sets.length;
const append = (h: H, id: string, items: unknown[], extra: H = {}) =>
  call('POST', `${SETS}/${id}/items`, { headers: { ...h, ...extra }, body: { items } });
const remove = (h: H, id: string, item_ids: string[]) => call('DELETE', `${SETS}/${id}/items`, { headers: h, body: { item_ids } });
const fields = async (res: Response) => (await res.json<{ error: { fields: Record<string, string> } }>()).error.fields;
const share = async (h: H, id: string) =>
  (await (await call('POST', `${SETS}/${id}/share`, { headers: h, body: {} })).json<{ token: string }>()).token;
const shown = (h: H, token: string, file_id: string) =>
  call('POST', '/shared-question-sets/picture', { headers: h, body: { token, file_id } });
const save = (h: H, token: string, e?: Env) =>
  call('POST', '/shared-question-sets/save', { headers: h, body: { token }, ...(e === undefined ? {} : { env: e }) });
const ticket = (h: H, over: Record<string, unknown> = {}) =>
  call('POST', '/uploads', { headers: h, body: { purpose: 'set_media', content_type: 'image/png', size: PNG.byteLength, ...over } });
const NOT_USABLE = 'activities.validation.mediaNotUsable';

/** The bucket with some calls replaced. */
function bucket(over: Partial<Pick<R2Bucket, 'get' | 'put' | 'delete'>>): Env {
  const real = env.UNICOU_R2_FILES;
  const fake = new Proxy(real, {
    get(target, key) {
      const own = (over as Record<string | symbol, unknown>)[key];
      if (own !== undefined) return own;
      const v = Reflect.get(target, key) as unknown;
      return typeof v === 'function' ? (v as (...a: unknown[]) => unknown).bind(target) : v;
    },
  });
  return testEnv({ UNICOU_R2_FILES: fake });
}
/** A transaction of its own, open until `end`. */
async function transaction() {
  const sql = postgres(env.UNICOU_DB.connectionString, { max: 1, fetch_types: false });
  await sql.unsafe('BEGIN');
  return {
    run: (query: string, params: string[] = []) => sql.unsafe(query, params),
    commit: async () => {
      await sql.unsafe('COMMIT');
      await sql.end();
    },
  };
}
async function withPolicy<T>(over: Record<string, number>, fn: () => Promise<T>): Promise<T> {
  const policy = POLICY as unknown as Record<string, number>;
  const before = Object.fromEntries(Object.keys(over).map((k) => [k, policy[k] as number]));
  Object.assign(policy, over);
  try {
    return await fn();
  } finally {
    Object.assign(policy, before);
  }
}
const OLD = POLICY.UNREFERENCED_FILE_TTL + DAY;

describe('set pictures: uploading', () => {
  it('needs no course, takes pictures only, and only the owner can load it', async () => {
    const me = await person();
    const t = await (await ticket(me.h, { name: 'fig.png' })).json<{ file_id: string; upload_token: string; upload_url: string }>();
    const put = await app.request(
      `${API}${t.upload_url}`,
      {
        method: 'PUT',
        body: PNG,
        headers: { Authorization: `Upload ${t.upload_token}`, 'Content-Type': 'image/png', 'Content-Length': String(PNG.byteLength) },
      },
      testEnv(),
    );
    expect(put.status).toBe(201);
    expect(await row(t.file_id)).toMatchObject({
      course_id: null,
      purpose: 'set_media',
      status: 'committed',
      r2_key: `u/${me.u.id}/set_media/${t.file_id}`,
    });
    const dl = await call('POST', `/uploads/${t.file_id}/download-url`, { headers: me.h });
    const file = await app.request(`${API}${(await dl.json<{ url: string }>()).url}`, {}, testEnv());
    expect(new Uint8Array(await file.arrayBuffer())).toEqual(PNG);
    for (const h of [(await person()).h, await bearer(await createUser({ role: 'admin' }))])
      expect((await call('POST', `/uploads/${t.file_id}/download-url`, { headers: h })).status).toBe(404);

    const cid = await createCourse(await createUser({ role: 'teacher' }));
    expect(await fields(await ticket(me.h, { course_id: cid }))).toHaveProperty('course_id');
    expect(await fields(await ticket(me.h, { purpose: 'item_media' }))).toHaveProperty('course_id');
    expect(await errCode(await ticket(me.h, { content_type: 'application/pdf' }))).toBe('upload.errTypeNotAllowed');
    expect((await ticket(me.h, { size: POLICY.IMAGE_MAX_BYTES + 1 })).status).toBe(413);
  });

  it('keeps to the number, size and open tickets of one person, also with several at once', async () => {
    const statuses = async (h: H) => (await Promise.all([1, 2, 3, 4].map(() => ticket(h)))).map((r) => r.status).sort();
    const byCount = await person();
    await withPolicy({ QUESTION_SET_MEDIA_FILES_MAX: 2 }, async () => {
      expect(await statuses(byCount.h)).toEqual([201, 201, 409, 409]);
      expect(await (await ticket(byCount.h)).json()).toEqual({
        error: { code: 'common.errLimitReached', what: 'set_media_files', max: 2 },
      });
    });
    const bySize = await person();
    await withPolicy({ QUESTION_SET_MEDIA_TOTAL_MAX_BYTES: 3 * PNG.byteLength }, async () => {
      expect(await statuses(bySize.h)).toEqual([201, 201, 201, 413]);
    });
    const byTicket = await person();
    await withPolicy({ UPLOAD_PENDING_MAX: 1 }, async () => {
      expect(await statuses(byTicket.h)).toEqual([201, 413, 413, 413]);
    });
  });

  it('an upload that ends after the account is gone leaves no object', async () => {
    const me = await person();
    const t = await (await ticket(me.h)).json<{ file_id: string; upload_token: string; upload_url: string }>();
    const real = env.UNICOU_R2_FILES;
    const e = bucket({
      put: (async (...a: Parameters<R2Bucket['put']>) => {
        const res = await real.put(...a);
        await d1.prepare(`UPDATE files SET status = 'orphaned' WHERE id = ?`).bind(t.file_id).run();
        return res;
      }) as R2Bucket['put'],
    });
    const headers = { Authorization: `Upload ${t.upload_token}`, 'Content-Type': 'image/png', 'Content-Length': String(PNG.byteLength) };
    expect((await app.request(`${API}${t.upload_url}`, { method: 'PUT', body: PNG, headers }, e)).status).toBe(409);
    expect(await objectsOf(me.u)).toBe(0);
  });
});

describe('set pictures: in a set', () => {
  it('are kept on questions and options; nobody else’s, no course’s, no unfinished and no unknown file is taken', async () => {
    const me = await person('teacher');
    const [a, b] = [await picture(me.u), await picture(me.u)];
    const made = await create(me.h, [single(a, b), text()]);
    const { items } = await get(me.h, made.id);
    expect([items[0]?.media_file_id, items[0]?.options.map((o) => o.media_file_id)]).toEqual([a, [null, b]]);
    expect([items[1]?.media_file_id, items[1]?.options]).toEqual([null, []]);

    const bad = [
      await picture((await person()).u),
      await picture(me.u, { purpose: 'item_media', course: await createCourse(me.u) }),
      await picture(me.u, { status: 'pending' }),
      await picture(me.u, { status: 'orphaned' }),
      uuidv7(),
    ];
    for (const id of bad) {
      const list = [text(), single(a, id), single(id, b)];
      const wrong = { 'items.1.options.1.media_file_id': NOT_USABLE, 'items.2.media_file_id': NOT_USABLE };
      for (const res of [
        await post(me.h, list),
        await call('PATCH', `${SETS}/${made.id}`, { headers: me.h, body: { rev: 0, items: list } }),
        await call('PUT', `${SETS}/${made.id}`, { headers: me.h, body: { title: 'x', items: list } }),
        await append(me.h, made.id, list),
      ])
        expect([res.status, await fields(res)]).toEqual([400, wrong]);
    }
    expect(await get(me.h, made.id)).toMatchObject({ rev: 0, item_count: 2 });
    expect(await count(me.h)).toBe(1);
    // An old rev is the first thing to know.
    const stale = await call('PATCH', `${SETS}/${made.id}`, { headers: me.h, body: { rev: 7, items: [single(uuidv7())] } });
    expect(stale.status).toBe(409);
  });

  it('a set from before there were pictures answers null everywhere', async () => {
    const me = await person();
    const { id } = await create(me.h, [single(null)]);
    await d1
      .prepare(
        `UPDATE question_sets SET items_json = (SELECT jsonb_agg((e - 'media_file_id') || jsonb_build_object('options',
           (SELECT jsonb_agg(o - 'media_file_id') FROM jsonb_array_elements(e -> 'options') o))) FROM jsonb_array_elements(items_json) e) WHERE id = ?`,
      )
      .bind(id)
      .run();
    const raw = await d1.prepare('SELECT items_json::text AS j FROM question_sets WHERE id = ?').bind(id).first<{ j: string }>();
    expect(raw?.j).not.toContain('media_file_id');
    const none = [{ media_file_id: null, options: [{ media_file_id: null }, { media_file_id: null }] }];
    expect((await get(me.h, id)).items).toMatchObject(none);
    const token = await share(me.h, id);
    const other = await person();
    const opened = await call('POST', '/shared-question-sets/open', { headers: other.h, body: { token } });
    expect(await opened.json()).toMatchObject({ items: none });
    const copy = await (await save(other.h, token)).json<Full>();
    expect((await get(other.h, copy.id)).items).toMatchObject(none);
    const out = await call('POST', '/me/data-export', { headers: me.h });
    expect(await out.json()).toMatchObject({ question_sets: [{ questions: none }] });
    await call('POST', '/reports', { headers: other.h, body: { kind: 'question_set', target_id: id, reason: 'spam' } });
    const report = await d1.prepare('SELECT id FROM content_reports WHERE target_id = ?').bind(id).first<{ id: string }>();
    const admin = await bearer(await createUser({ role: 'admin' }));
    expect(await (await call('GET', `/admin/reports/${report?.id}`, { headers: admin })).json()).toMatchObject({ items: none });
  });
});

describe('question sets: adding and removing questions', () => {
  it('adds at the end and takes back exactly those; the others and their results stay', async () => {
    const me = await person();
    const pic = await picture(me.u);
    const made = await create(me.h, [text('one')]);
    const first = (await get(me.h, made.id)).items[0]?.id as string;
    const progress = { [first]: { last_correct: true, wrong_count: 1, at: 5 } };
    await call('PUT', `${SETS}/${made.id}/progress`, { headers: me.h, body: { items: progress } });

    const res = await append(me.h, made.id, [single(pic), text('三')]);
    expect(res.status).toBe(201);
    const { item_ids, ...meta } = await res.json<Full>();
    expect(meta).toMatchObject({ id: made.id, title: 'S', rev: 1, item_count: 3 });
    const full = await get(me.h, made.id);
    expect(full.items.map((i) => i.id)).toEqual([first, ...item_ids]);
    expect(full.items[1]?.media_file_id).toBe(pic);
    // The size is what storing the whole list would have given.
    const whole = await call('PATCH', `${SETS}/${made.id}`, { headers: me.h, body: { rev: 1, items: full.items } });
    expect((await whole.json<Full>()).bytes).toBe(meta.bytes);

    const back = await remove(me.h, made.id, [...item_ids, uuidv7()]);
    expect([back.status, await back.json()]).toMatchObject([200, { rev: 3, item_count: 1, bytes: made.bytes }]);
    expect(await get(me.h, made.id)).toMatchObject({ items: [{ id: first }], progress });
    expect((await remove(me.h, made.id, item_ids)).status).toBe(404);
    // Into an empty set, too.
    expect((await remove(me.h, made.id, [first])).status).toBe(200);
    const again = await (await append(me.h, made.id, [{ ...text('one'), id: first }])).json<Full>();
    expect(again).toMatchObject({ item_count: 1, bytes: made.bytes });
  });

  it('is only for the owner, and 1 to 200 at a time', async () => {
    const [me, other] = [await person(), await person()];
    const made = await create(me.h, [text()]);
    const { items } = await get(me.h, made.id);
    expect((await append(other.h, made.id, [text()])).status).toBe(404);
    expect((await remove(other.h, made.id, [items[0]?.id as string])).status).toBe(404);
    expect((await append(me.h, uuidv7(), [text()])).status).toBe(404);
    const many = Array.from({ length: POLICY.QUESTION_IMPORT_MAX_ROWS + 1 }, () => text());
    for (const list of [[], many]) expect((await append(me.h, made.id, list)).status).toBe(400);
    expect((await remove(me.h, made.id, [])).status).toBe(400);
    expect((await get(me.h, made.id)).rev).toBe(0);
  });

  it('adds up to 500 questions, 512 KB and the person’s total, and never the same id twice', async () => {
    const me = await person();
    const part = Array.from({ length: 200 }, () => text());
    const made = await create(me.h, [...part, ...part, ...part.slice(0, 99)]);
    const known = (await get(me.h, made.id)).items[0]?.id;
    expect(await fields(await append(me.h, made.id, [{ ...text(), id: known }]))).toEqual({ items: 'qset.validation.duplicateItem' });
    expect(await fields(await append(me.h, made.id, [text(), text()]))).toEqual({ items: 'qset.validation.tooManyItems' });
    expect((await append(me.h, made.id, [text()])).status).toBe(201);

    // Bodies over the usual 64 KB are fine; the stored size decides.
    const big = await create(me.h, []);
    const wide = Array.from({ length: 30 }, () => text('題'.repeat(3000)));
    expect((await append(me.h, big.id, wide)).status).toBe(201);
    const over = await append(me.h, big.id, wide);
    expect([over.status, await over.json()]).toMatchObject([413, { error: { max_bytes: POLICY.QUESTION_SET_MAX_BYTES } }]);
    await withPolicy({ QUESTION_SETS_TOTAL_MAX_BYTES: 300_000 }, async () => {
      expect(await errCode(await append(me.h, big.id, wide.slice(0, 5)))).toBe('qset.errStorageFull');
    });
    expect((await get(me.h, big.id)).item_count).toBe(30);
  });

  it('loses nothing when several happen at once, and an edit made on an old list is refused', async () => {
    const me = await person();
    const made = await create(me.h, [text('start')]);
    const res = await Promise.all(['a', 'b', 'c', 'd'].map((p) => append(me.h, made.id, [text(p)])));
    expect(res.map((r) => r.status)).toEqual([201, 201, 201, 201]);
    const added = await Promise.all(res.map(async (r) => (await r.json<Full>()).item_ids[0] as string));
    expect((await get(me.h, made.id)).items.map((i) => i.prompt).sort()).toEqual(['a', 'b', 'c', 'd', 'start']);
    expect((await call('PATCH', `${SETS}/${made.id}`, { headers: me.h, body: { rev: 0, items: [text()] } })).status).toBe(409);
    const mixed = await Promise.all([
      remove(me.h, made.id, added.slice(0, 1)),
      remove(me.h, made.id, added.slice(1, 2)),
      append(me.h, made.id, [text('e')]),
    ]);
    expect(mixed.map((r) => r.status)).toEqual([200, 200, 201]);
    const full = await get(me.h, made.id);
    expect(full.items.map((i) => i.prompt).sort()).toEqual(['c', 'd', 'e', 'start']);
    expect(full).toMatchObject({ rev: 7, item_count: 4 });
  });

  it('a resend with the same Idempotency-Key adds nothing', async () => {
    const me = await person();
    const made = await create(me.h, []);
    const key = { 'Idempotency-Key': crypto.randomUUID() };
    const first = await (await append(me.h, made.id, [text()], key)).json();
    const again = await append(me.h, made.id, [text()], key);
    expect([again.headers.get('Idempotent-Replayed'), await again.json()]).toEqual(['true', first]);
    expect((await get(me.h, made.id)).item_count).toBe(1);
  });
});

describe('set pictures: behind a share link', () => {
  async function shared() {
    const [owner, other] = [await person(), await person()];
    const [a, b] = [await picture(owner.u), await picture(owner.u)];
    const made = await create(owner.h, [single(a, b), single(a), text()]);
    return { owner, other, a, b, id: made.id, token: await share(owner.h, made.id) };
  }

  it('shows the pictures of that set, on questions and options, and nothing else; every refusal is the same', async () => {
    const x = await shared();
    const opened = await call('POST', '/shared-question-sets/open', { headers: x.other.h, body: { token: x.token } });
    expect(await opened.json()).toMatchObject({
      items: [{ media_file_id: x.a, options: [{ media_file_id: null }, { media_file_id: x.b }] }, {}, {}],
    });
    for (const id of [x.a, x.b]) {
      const res = await shown(x.other.h, x.token, id);
      expect([res.status, res.headers.get('Cache-Control')]).toEqual([200, 'private, no-store']);
      const { url, expires_in } = await res.json<{ url: string; expires_in: number }>();
      expect(expires_in).toBe(POLICY.DOWNLOAD_TOKEN_TTL / 1000);
      expect((await app.request(`${API}${url}`, {}, testEnv())).status).toBe(200);
      // The link does not open the ordinary way to it.
      expect((await call('POST', `/uploads/${id}/download-url`, { headers: x.other.h })).status).toBe(404);
    }
    const refused = async (token: string, id: string) => {
      const res = await shown(x.other.h, token, id);
      expect([res.status, await res.json()]).toEqual([404, { error: { code: 'qset.errShareNotFound' } }]);
    };
    await refused(x.token, await picture(x.owner.u)); // not in the set
    await refused(x.token, await picture(x.other.u));
    await refused(x.token, uuidv7());
    await refused('A'.repeat(43), x.a);
    await refused('x', x.a);
    await d1
      .prepare('INSERT INTO user_blocks (blocker_id, blocked_id, created_at) VALUES (?, ?, 1) ON CONFLICT DO NOTHING')
      .bind(x.owner.u.id, x.other.u.id)
      .run();
    await refused(x.token, x.a);
    await d1.prepare('DELETE FROM user_blocks WHERE blocker_id = ?').bind(x.owner.u.id).run();
    expect((await shown(x.other.h, x.token, x.a)).status).toBe(200);
    await call('DELETE', `${SETS}/${x.id}/share`, { headers: x.owner.h });
    await refused(x.token, x.a);
  });

  const open = async (h: H, token: string) =>
    (await call('POST', '/shared-question-sets/open', { headers: h, body: { token } })).json<{ pictures: Pictures }>();

  it('opening a set gives the addresses of its first pictures, for that person only', async () => {
    const x = await shared();
    for (const [who, pictures] of [
      [x.other, (await open(x.other.h, x.token)).pictures],
      [x.owner, (await get(x.owner.h, x.id)).pictures],
    ] as const) {
      expect(Object.keys(pictures.urls)).toEqual([x.a, x.b]);
      expect(pictures.expires_in).toBe(POLICY.DOWNLOAD_TOKEN_TTL / 1000);
      const stranger = who === x.other ? x.owner : x.other;
      for (const url of Object.values(pictures.urls)) {
        expect((await app.request(`${API}${url}`, { headers: who.h }, testEnv())).status).toBe(200);
        expect((await app.request(`${API}${url}`, { headers: stranger.h }, testEnv())).status).toBe(404);
      }
    }
    await withPolicy({ QUESTION_SET_PICTURE_URLS: 1 }, async () => {
      expect(Object.keys((await get(x.owner.h, x.id)).pictures.urls)).toEqual([x.a]);
    });
  });

  it('gives no address for a file that is not the owner’s, not a set’s or not there any more', async () => {
    const x = await shared();
    const put = (at: string, id: string) =>
      d1
        .prepare(`UPDATE question_sets SET items_json = jsonb_set(items_json, ?::text::text[], to_jsonb(?::text)) WHERE id = ?`)
        .bind(at, id, x.id)
        .run();
    await put('{0,media_file_id}', await picture((await person()).u));
    await put('{1,media_file_id}', await picture(x.owner.u, { purpose: 'answer_image' }));
    await d1.prepare(`UPDATE files SET status = 'orphaned' WHERE id = ?`).bind(x.b).run();
    expect((await open(x.other.h, x.token)).pictures.urls).toEqual({});
    expect((await get(x.owner.h, x.id)).pictures.urls).toEqual({});
  });

  it('cannot be made to show or copy somebody else’s file by naming it in the questions', async () => {
    const x = await shared();
    const secret = await picture((await person()).u);
    await d1
      .prepare(`UPDATE question_sets SET items_json = jsonb_set(items_json, '{0,media_file_id}', to_jsonb(?::text)) WHERE id = ?`)
      .bind(secret, x.id)
      .run();
    expect((await shown(x.other.h, x.token, secret)).status).toBe(404);
    const copy = await (await save(x.other.h, x.token)).json<Full>();
    expect((await get(x.other.h, copy.id)).items[0]).toMatchObject({ media_file_id: null });
  });

  it('has a limit of its own, so many pictures do not use up the looks and saves', async () => {
    const x = await shared();
    const keys: string[] = [];
    const limiter = {
      limit: ({ key }: { key: string }) => {
        keys.push(key);
        return Promise.resolve({ success: true });
      },
    };
    const names = Object.keys(env).filter((k) => /^UNICOU_LIMIT_\d+_PER_MIN$/.test(k));
    const e = testEnv({ ...(Object.fromEntries(names.map((k) => [k, limiter])) as Partial<Env>), RATE_LIMIT_IN_TEST: '1' });
    await call('POST', '/shared-question-sets/picture', { headers: x.other.h, body: { token: 'x', file_id: x.a }, env: e });
    expect(keys).toContain(`shared-set-picture:u:${x.other.u.id}`);
    expect(keys.filter((k) => k.startsWith('shared-question-sets:') || k.startsWith('download-url:'))).toEqual([]);
  });

  it('a saved copy has files of its own and outlives the original', async () => {
    const x = await shared();
    const made = await (await save(x.other.h, x.token)).json<Full>();
    const copy = await get(x.other.h, made.id);
    const own = await filesOf(x.other.u);
    expect(own).toHaveLength(2);
    expect(
      own.every((f) => f.status === 'committed' && f.purpose === 'set_media' && f.r2_key === `u/${x.other.u.id}/set_media/${f.id}`),
    ).toBe(true);
    const [p, q] = [copy.items[0]?.media_file_id, copy.items[0]?.options[1]?.media_file_id];
    expect([p, q].sort()).toEqual(own.map((f) => f.id));
    expect(copy.items[1]?.media_file_id).toBe(p);
    expect([x.a, x.b]).not.toContain(p);
    const sent = await call('PATCH', `${SETS}/${copy.id}`, { headers: x.other.h, body: { rev: 0, items: copy.items } });
    expect((await sent.json<Full>()).bytes).toBe(made.bytes);

    expect((await call('DELETE', '/me', { headers: x.owner.h })).status).toBe(204);
    await cleanupFiles(env);
    expect([await row(x.a), await objectsOf(x.owner.u)]).toEqual([null, 0]);
    const dl = await call('POST', `/uploads/${p}/download-url`, { headers: x.other.h });
    expect((await app.request(`${API}${(await dl.json<{ url: string }>()).url}`, {}, testEnv())).status).toBe(200);
  });

  it('refuses to copy more pictures than one request may, before any is copied', async () => {
    const x = await shared();
    await withPolicy({ COPY_MEDIA_FILES_MAX: 1 }, async () => {
      const res = await save(x.other.h, x.token);
      expect(res.status).toBe(409);
      expect(await res.json()).toMatchObject({ error: { code: 'common.errLimitReached', what: 'set_media_files', max: 1 } });
    });
    expect(await count(x.other.h)).toBe(0);
    expect(await filesOf(x.other.u)).toHaveLength(0);
  });

  it('a save that fails leaves no set, row or object: storage error, set edited meanwhile, link closed meanwhile, no room', async () => {
    const x = await shared();
    const real = env.UNICOU_R2_FILES;
    const nothing = async () => {
      expect([await count(x.other.h), await filesOf(x.other.u), await objectsOf(x.other.u)]).toEqual([0, [], 0]);
      expect([await stored(`u/${x.owner.u.id}/set_media/${x.a}`), (await row(x.a))?.status]).toEqual([true, 'committed']);
    };
    let puts = 0;
    const failing = bucket({
      put: ((...a: Parameters<R2Bucket['put']>) =>
        ++puts === 2 ? Promise.reject(new Error('R2 down')) : real.put(...a)) as R2Bucket['put'],
    });
    expect((await save(x.other.h, x.token, failing)).status).toBe(500);
    await nothing();

    const during = (what: () => Promise<unknown>) => {
      let once: Promise<unknown> | undefined;
      return bucket({
        get: async (key: string) => {
          await (once ??= what());
          return real.get(key);
        },
      });
    };
    const edited = await save(
      x.other.h,
      x.token,
      during(() => append(x.owner.h, x.id, [text()])),
    );
    expect([edited.status, await errCode(edited)]).toEqual([409, 'common.errConflict']);
    await nothing();
    const filled = during(() =>
      d1
        .prepare(
          `INSERT INTO question_sets (id, owner_id, title, items_json, item_count, bytes, created_at, updated_at) VALUES ('full', ?, 'x', '[]', 0, ?::int, now(), now())`,
        )
        .bind(x.other.u.id, POLICY.QUESTION_SETS_TOTAL_MAX_BYTES)
        .run(),
    );
    expect(await errCode(await save(x.other.h, x.token, filled))).toBe('qset.errStorageFull');
    await d1.prepare(`DELETE FROM question_sets WHERE id = 'full'`).run();
    await nothing();
    await withPolicy({ QUESTION_SET_MEDIA_FILES_MAX: 1 }, async () => {
      expect((await save(x.other.h, x.token)).status).toBe(409);
    });
    await nothing();
    const closed = during(() => call('DELETE', `${SETS}/${x.id}/share`, { headers: x.owner.h }));
    expect(await errCode(await save(x.other.h, x.token, closed))).toBe('qset.errShareNotFound');
    await nothing();
  });

  it('a picture whose object is gone is left out of the copy, with nothing left waiting', async () => {
    const x = await shared();
    await env.UNICOU_R2_FILES.delete(`u/${x.owner.u.id}/set_media/${x.b}`);
    const { id } = await (await save(x.other.h, x.token)).json<Full>();
    expect((await get(x.other.h, id)).items[0]).toMatchObject({
      media_file_id: expect.any(String) as string,
      options: [{}, { media_file_id: null }],
    });
    expect(await filesOf(x.other.u)).toMatchObject([{ status: 'committed' }]);
  });

  it('taking back never touches what was committed after all', async () => {
    const me = await person();
    const [done, waiting] = [await picture(me.u), await picture(me.u, { status: 'pending' })];
    await dropPendingFiles(env, [done, waiting]);
    expect((await filesOf(me.u)).map((f) => f.id)).toEqual([done]);
    expect([await stored(`u/${me.u.id}/set_media/${done}`), await stored(`u/${me.u.id}/set_media/${waiting}`)]).toEqual([true, false]);
    // The storage does not answer: the row stays for the cleanup.
    const later = await picture(me.u, { status: 'pending' });
    await dropPendingFiles(bucket({ delete: () => Promise.reject(new Error('R2 down')) }), [later]);
    expect((await row(later))?.status).toBe('orphaned');
  });
});

describe('set pictures: into a course', () => {
  it('are copied as the course’s own, the same file on a question and an option once for each', async () => {
    const t = await person('teacher');
    const cid = await createCourse(t.u);
    const pic = await picture(t.u);
    const made = await create(t.h, [single(pic, pic), single(pic)]);
    const { items } = await get(t.h, made.id);
    const add = (e?: Env) =>
      call('POST', `${SETS}/${made.id}/add-to-course`, {
        headers: t.h,
        body: { course_id: cid, item_ids: items.map((i) => i.id) },
        ...(e === undefined ? {} : { env: e }),
      });
    const inCourse = async () => (await filesOf(t.u)).filter((f) => f.course_id === cid);

    let puts = 0;
    const real = env.UNICOU_R2_FILES;
    const failing = bucket({
      put: ((...a: Parameters<R2Bucket['put']>) =>
        ++puts === 2 ? Promise.reject(new Error('R2 down')) : real.put(...a)) as R2Bucket['put'],
    });
    expect((await add(failing)).status).toBe(500);
    expect([await inCourse(), (await real.list({ prefix: `c/${cid}/` })).objects.length]).toEqual([[], 0]);

    const { activity_ids } = await (await add()).json<{ activity_ids: string[] }>();
    const mine = await inCourse();
    expect(mine.map((f) => [f.purpose, f.status]).sort()).toEqual([
      ['item_media', 'committed'],
      ['option_media', 'committed'],
    ]);
    const idOf = (purpose: string) => mine.find((f) => f.purpose === purpose)?.id;
    const a = await (await call('GET', `/activities/${activity_ids[0]}`, { headers: t.h })).json<{ rev: number; items: Item[] }>();
    expect(a.items[0]).toMatchObject({
      media_file_id: idOf('item_media'),
      options: [{ media_file_id: null }, { media_file_id: idOf('option_media') }],
    });
    expect(
      (await stored(`c/${cid}/item_media/${idOf('item_media')}`)) && (await stored(`c/${cid}/option_media/${idOf('option_media')}`)),
    ).toBe(true);
    // The question can be used like any other: its pictures pass the course's own check.
    const dup = await call('POST', `/activities/${activity_ids[0]}/duplicate`, { headers: t.h, body: {} });
    expect(dup.status).toBeLessThan(300);
    // And they stay when the set goes.
    await call('DELETE', `${SETS}/${made.id}`, { headers: t.h });
    await age(pic, OLD);
    for (const f of mine) await age(f.id, OLD);
    await cleanupFiles(env);
    expect([await row(pic), (await inCourse()).length]).toEqual([null, 2]);
  });
});

describe('set pictures: from a file', () => {
  const item = (question: string, second: string) =>
    strToU8(`<?xml version="1.0"?><qti-assessment-item xmlns="http://www.imsglobal.org/xsd/imsqtiasi_v3p0" identifier="x" title="T">
      <qti-response-declaration identifier="RESPONSE" cardinality="single" base-type="identifier"><qti-correct-response><qti-value>A</qti-value></qti-correct-response></qti-response-declaration>
      <qti-item-body>${question}<qti-choice-interaction response-identifier="RESPONSE" max-choices="1"><qti-simple-choice identifier="A">Yes</qti-simple-choice><qti-simple-choice identifier="B">${second}</qti-simple-choice></qti-choice-interaction></qti-item-body></qti-assessment-item>`);
  const zip = zipSync({
    'q1.xml': item('<p>With a figure <img src="a.png" alt="fig"/></p>', 'No'),
    'q2.xml': item('<p>Which one? <img src="a.png" alt=""/></p>', '<img src="b.png" alt=""/>'),
    'a.png': PNG,
    'b.png': PNG,
  });
  async function send(path: string, h: H, body: Uint8Array = zip, e: Env = testEnv()) {
    const ctx = createExecutionContext();
    const res = await app.request(
      `${API}/api/v1${path}`,
      { method: 'POST', headers: { ...h, 'Content-Type': 'application/zip' }, body },
      e,
      ctx,
    );
    await waitOnExecutionContext(ctx);
    return res;
  }

  it('QTI: the preview says which questions have one and stores nothing; the import keeps each once', async () => {
    const me = await person();
    const p = await (await send(`${SETS}/preview`, me.h)).json<{ rows: { has_image: boolean; warnings: { code: string }[] }[] }>();
    expect(p).toMatchObject({
      valid_count: 2,
      rows: [{ has_image: true }, { has_image: true, options: [{ has_image: false }, { has_image: true }] }],
    });
    expect(p.rows.flatMap((r) => r.warnings.map((w) => w.code))).not.toContain('imageDropped');
    expect([await filesOf(me.u), await objectsOf(me.u), await count(me.h)]).toEqual([[], 0, 0]);

    const res = await send(`${SETS}?title=q`, me.h);
    expect(res.status).toBe(201);
    const made = await res.json<Full>();
    expect(made).toMatchObject({ item_count: 2, skipped: 0 });
    const { items } = await get(me.h, made.id);
    const own = await filesOf(me.u);
    expect(own.map((f) => [f.original_name, f.status, f.purpose]).sort()).toEqual([
      ['a.png', 'committed', 'set_media'],
      ['b.png', 'committed', 'set_media'],
    ]);
    const idOf = (name: string) => own.find((f) => f.original_name === name)?.id;
    expect(items.map((i) => i.media_file_id)).toEqual([idOf('a.png'), idOf('a.png')]);
    expect(items[1]?.options.map((o) => o.media_file_id)).toEqual([null, idOf('b.png')]);
    expect((await call('PATCH', `${SETS}/${made.id}`, { headers: me.h, body: { rev: 0, items } })).status).toBe(200);
  });

  it('QTI: a question that cannot be imported may be skipped, and its picture is not kept', async () => {
    const me = await person();
    const mixed = zipSync({
      'q1.xml': item('<p>With a figure <img src="a.png" alt="fig"/></p>', 'No'),
      'q2.xml': item('<p>Which one? <img src="b.png" alt=""/></p>', ''),
      'a.png': PNG,
      'b.png': PNG,
    });
    const p = await (
      await send(`${SETS}/preview`, me.h, mixed)
    ).json<{ valid_count: number; rows: { errors: { message: string }[]; has_image: boolean }[] }>();
    expect(p.valid_count).toBe(1);
    expect(p.rows[0]).toMatchObject({ errors: [], has_image: true });
    expect(p.rows[1]?.errors.map((e) => e.message)).toEqual(['qimport.validation.qtiEmptyOption']);
    expect((await send(`${SETS}?title=q`, me.h, mixed)).status).toBe(422);
    expect([await filesOf(me.u), await objectsOf(me.u)]).toEqual([[], 0]);
    const res = await send(`${SETS}?title=q&skip_invalid=1`, me.h, mixed);
    expect(await res.json()).toMatchObject({ item_count: 1, skipped: 1 });
    expect(await filesOf(me.u)).toMatchObject([{ original_name: 'a.png', status: 'committed' }]);
    expect(await objectsOf(me.u)).toBe(1);
  });

  it('a package may be as large as in a course, and a failed import leaves nothing', async () => {
    const me = await person();
    const noise = new Uint8Array(2 * 1024 * 1024);
    for (let i = 0; i < noise.length; i += 65_536) crypto.getRandomValues(noise.subarray(i, i + 65_536));
    noise.set(PNG);
    const large = zipSync({ 'q1.xml': item('<p>Big <img src="a.png" alt=""/></p>', 'No'), 'a.png': noise });
    expect(large.byteLength).toBeGreaterThan(POLICY.QUESTION_IMPORT_BODY_MAX);
    expect((await send(`${SETS}/preview`, me.h, large)).status).toBe(200);
    const broken = bucket({ put: () => Promise.reject(new Error('R2 down')) });
    expect((await send(`${SETS}?title=q`, me.h, zip, broken)).status).toBe(500);
    await withPolicy({ QUESTION_SET_MEDIA_FILES_MAX: 1 }, async () => {
      expect((await send(`${SETS}?title=q`, me.h)).status).toBe(409);
    });
    expect([await filesOf(me.u), await objectsOf(me.u), await count(me.h)]).toEqual([[], 0, 0]);
  });
});

describe('set pictures: cleanup', () => {
  const status = async (id: string) => (await row(id))?.status;

  it('removes old ones no set shows; keeps those in use on a question or an option, and recent ones', async () => {
    const [me, other] = [await person(), await person()];
    const [onItem, onOption, unused, recent, foreign] = [
      await picture(me.u),
      await picture(me.u),
      await picture(me.u, { age: OLD }),
      await picture(me.u),
      await picture(me.u, { age: OLD }),
    ];
    const made = await create(me.h, [single(onItem), single(null, onOption)]);
    // Another person's questions that name it do not keep it.
    const theirs = await create(other.h, [single(null)]);
    await d1
      .prepare(`UPDATE question_sets SET items_json = jsonb_set(items_json, '{0,media_file_id}', to_jsonb(?::text)) WHERE id = ?`)
      .bind(foreign, theirs.id)
      .run();
    for (const id of [onItem, onOption]) await age(id, OLD);
    await cleanupFiles(env);
    expect([await status(onItem), await status(onOption), await status(recent)]).toEqual(['committed', 'committed', 'committed']);
    expect([await row(unused), await row(foreign)]).toEqual([null, null]);
    expect(await stored(`u/${me.u.id}/set_media/${unused}`)).toBe(false);
    // Not looked at again before another week.
    expect((await row(onItem))?.committed_at).toBeGreaterThan(Date.now() - DAY);

    await call('DELETE', `${SETS}/${made.id}`, { headers: me.h });
    await cleanupFiles(env);
    expect(await status(onItem)).toBe('committed');
    await age(onItem, OLD);
    await cleanupFiles(env);
    expect(await row(onItem)).toBeNull();
  });

  it('works through more than one batch, whatever is in use at the front', async () => {
    const me = await person();
    const used = [await picture(me.u), await picture(me.u)];
    await create(
      me.h,
      used.map((id) => single(id)),
    );
    for (const id of used) await age(id, 2 * OLD);
    const unused = await picture(me.u, { age: OLD });
    await withPolicy({ CRON_BATCH_LIMIT: 2 }, async () => {
      expect((await cleanupFiles(env)).more).toBe(true);
      expect(await status(unused)).toBe('committed');
      expect((await cleanupFiles(env)).more).toBe(false);
    });
    expect([await row(unused), await status(used[0] as string), await status(used[1] as string)]).toEqual([null, 'committed', 'committed']);
  });

  it('keeps what an AI tool’s change may bring back for 30 days', async () => {
    const me = await person();
    const [kept, gone] = [await picture(me.u, { age: OLD }), await picture(me.u, { age: OLD })];
    const change = (file: string, days: number) =>
      d1
        .prepare(
          `INSERT INTO ai_changes (id, actor_id, target, target_id, action, before_json, created_at)
           VALUES (?, ?, 'question_set', 'x', 'delete', ?::jsonb, now() - make_interval(days => ?::int))`,
        )
        .bind(uuidv7(), me.u.id, JSON.stringify({ title: 'S', items: [single(null, file)] }), days)
        .run();
    await change(kept, 29);
    await change(gone, 31);
    await cleanupFiles(env);
    expect([await status(kept), await row(gone)]).toEqual(['committed', null]);
  });

  it('never takes a picture a write is just putting into a set', async () => {
    const me = await person();
    const pic = await picture(me.u, { age: OLD });
    const made = await create(me.h, []);
    const tx = await transaction();
    await tx.run(`UPDATE files SET committed_at = ${Date.now()} WHERE id = $1`, [pic]);
    await tx.run(`UPDATE question_sets SET items_json = $1::text::jsonb WHERE id = $2`, [JSON.stringify([single(pic)]), made.id]);
    await cleanupFiles(env);
    await tx.commit();
    await cleanupFiles(env);
    expect(await status(pic)).toBe('committed');
  });

  it('a set cannot be saved with a picture that is being cleaned up at that moment', async () => {
    const me = await person();
    const pic = await picture(me.u, { age: OLD });
    const tx = await transaction();
    await tx.run(`UPDATE files SET status = 'orphaned' WHERE id = $1`, [pic]);
    const saving = post(me.h, [single(pic)]);
    await new Promise((r) => setTimeout(r, 200));
    await tx.commit();
    const res = await saving;
    expect([res.status, await fields(res)]).toEqual([400, { 'items.0.media_file_id': NOT_USABLE }]);
    expect(await count(me.h)).toBe(0);
  });

  it('naming a picture in any write keeps it for another week', async () => {
    const me = await person();
    const made = await create(me.h, []);
    const now = async (id: string) => ((await row(id))?.committed_at ?? 0) > Date.now() - DAY;
    const writes: ((id: string) => Promise<Response>)[] = [
      (id) => post(me.h, [single(id)]),
      (id) => append(me.h, made.id, [single(null, id)]),
      (id) => call('PATCH', `${SETS}/${made.id}`, { headers: me.h, body: { rev: 1, items: [single(id)] } }),
      (id) => call('PUT', `${SETS}/${made.id}`, { headers: me.h, body: { title: 'S', items: [single(id)] } }),
    ];
    for (const write of writes) {
      const id = await picture(me.u, { age: OLD });
      expect((await write(id)).status).toBeLessThan(300);
      expect(await now(id)).toBe(true);
    }
  });

  it('a write leaves the pictures alone that the cleanup will not look at soon', async () => {
    const me = await person();
    const [fresh, old] = [await picture(me.u, { age: 2 * DAY }), await picture(me.u, { age: POLICY.UNREFERENCED_FILE_TTL - DAY / 2 })];
    const at = async (id: string) => (await row(id))?.committed_at ?? 0;
    const before = await at(fresh);
    await create(me.h, [single(fresh, old)]);
    expect(await at(fresh)).toBe(before);
    expect(await at(old)).toBeGreaterThan(Date.now() - DAY);
  });
});

describe('set pictures: account', () => {
  it('are listed in the export and go with the account, unfinished ones too', async () => {
    const [me, other] = [await person(), await person()];
    const [pic, waiting] = [await picture(me.u), await picture(me.u, { status: 'pending' })];
    await picture(me.u, { status: 'orphaned' });
    await create(me.h, [single(pic)]);
    const out = await (
      await call('POST', '/me/data-export', { headers: me.h })
    ).json<{ question_set_pictures: unknown[]; question_sets: unknown }>();
    expect(out.question_sets).toMatchObject([{ questions: [{ media_file_id: pic }] }]);
    expect(out.question_set_pictures).toEqual(
      [
        [pic, 'committed'],
        [waiting, 'pending'],
      ].map(([id, status]) => ({
        id,
        name: 'me.png',
        content_type: 'image/png',
        size_bytes: PNG.byteLength,
        status,
        created_at: expect.any(Number) as number,
      })),
    );
    const { url } = await (await call('POST', `/uploads/${pic}/download-url`, { headers: me.h })).json<{ url: string }>();
    const theirs = await picture(other.u);
    expect((await call('DELETE', '/me', { headers: me.h })).status).toBe(204);
    expect((await filesOf(me.u)).map((f) => [f.status, f.original_name])).toEqual(Array.from({ length: 3 }, () => ['orphaned', null]));
    // A link handed out before stops working at once.
    expect((await app.request(`${API}${url}`, {}, testEnv())).status).toBe(404);
    await cleanupFiles(env);
    expect([await filesOf(me.u), await objectsOf(me.u), (await row(theirs))?.status]).toEqual([[], 0, 'committed']);
  });

  it('follow their sets when accounts are merged, also while the cleanup runs', async () => {
    const [keep, drop, friend] = [await person(), await person(), await person()];
    const pic = await picture(drop.u);
    const made = await create(drop.h, [single(pic)]);
    const token = await share(drop.h, made.id);
    await mergeData(env, keep.u.id, drop.u.id, {});
    await age(pic, OLD);
    await cleanupFiles(env);
    expect((await call('POST', `/uploads/${pic}/download-url`, { headers: keep.h })).status).toBe(200);
    expect((await shown(friend.h, token, pic)).status).toBe(200);

    await age(pic, OLD);
    const tx = await transaction();
    await tx.run('UPDATE files SET owner_id = $1 WHERE id = $2', [friend.u.id, pic]);
    await tx.run('UPDATE question_sets SET owner_id = $1 WHERE id = $2', [friend.u.id, made.id]);
    await cleanupFiles(env);
    await tx.commit();
    await cleanupFiles(env);
    expect(await row(pic)).toMatchObject({ status: 'committed', owner_id: friend.u.id });
  });
});
