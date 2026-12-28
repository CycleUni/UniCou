import { d1 } from '../pg';
/**
 * Sharing a question set by link (SDD §22.82): the owner's switch, what the link shows, saving a copy (limits, two at once, resends),
 * who it stops working for, reports, and that the token stays out of logs, exports and stored answers.
 */
import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { setQueryProbe } from '../../src/db';
import type { Env } from '../../src/env';
import { uuidv7 } from '../../src/lib/ids';
import { POLICY } from '../../src/lib/policy';
import { mergeData } from '../../src/services/accounts/linking';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createUser, type TestUser } from '../helpers/fixtures';

const SETS = '/me/question-sets';
const OPEN = '/shared-question-sets/open';
const SAVE = '/shared-question-sets/save';
const ITEMS = [
  {
    type: 'single',
    prompt: 'Tallest?',
    options: [
      { label: 'Yushan', is_correct: true },
      { label: 'Xueshan', misconception: 'mixed up' },
    ],
    allow_other: true,
    tags: ['geo'],
    chapter: 'Ch 1',
  },
  { type: 'multi', prompt: 'Poll?', options: [{ label: 'a' }, { label: 'b' }] },
  { type: 'text', prompt: 'Capital?', correct_text: 'Taipei\nTaipei City' },
];

type H = Record<string, string>;
interface Person {
  u: TestUser;
  h: H;
}
interface Item {
  id: string;
}
interface Full {
  id: string;
  title: string;
  rev: number;
  bytes: number;
  item_count: number;
  updated_at: number;
  items: Item[];
  progress: Record<string, unknown>;
  share: { token: string; shared_at: number } | null;
}

/** What fixtures.ts createUser calls them. */
const nameOf = (p: Person) => `User ${p.u.id.slice(-4)}`;

async function person(): Promise<Person> {
  const u = await createUser();
  return { u, h: await bearer(u) };
}
const get = async (h: H, id: string) => (await call('GET', `${SETS}/${id}`, { headers: h })).json<Full>();
const list = async (h: H) => (await (await call('GET', SETS, { headers: h })).json<{ sets: Full[] }>()).sets;
const share = async (h: H, id: string, body: unknown = {}) => {
  const res = await call('POST', `${SETS}/${id}/share`, { headers: h, body });
  expect(res.status).toBe(200);
  return (await res.json<{ token: string }>()).token;
};
const open = (h: H, token: string) => call('POST', OPEN, { headers: h, body: { token } });
const save = (h: H, token: string, extra: H = {}) => call('POST', SAVE, { headers: { ...h, ...extra }, body: { token } });

async function shared(items: unknown[] = ITEMS) {
  const owner = await person();
  const res = await call('POST', SETS, { headers: owner.h, body: { title: 'Midterm', items } });
  expect(res.status).toBe(201);
  const { id } = await res.json<Full>();
  return { owner, id, token: await share(owner.h, id), other: await person() };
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
/** Neither looking nor saving works, with the one answer that says nothing about why. */
async function closed(h: H, token: string) {
  for (const send of [open, save]) {
    const res = await send(h, token);
    expect([res.status, await res.json()]).toEqual([404, { error: { code: 'qset.errShareNotFound' } }]);
  }
}

afterEach(() => {
  vi.restoreAllMocks();
  setQueryProbe(undefined);
});

describe('shared question sets: the owner’s switch', () => {
  it('is off at first; turning it on twice keeps the link, a new one ends the old, off ends it, and nothing counts as an edit', async () => {
    const owner = await person();
    const made = await (await call('POST', SETS, { headers: owner.h, body: { title: 'S', items: ITEMS } })).json<Full>();
    const before = await get(owner.h, made.id);
    expect(before.share).toBeNull();
    const first = await share(owner.h, made.id);
    // 256 random bits, safe in an address.
    expect(first).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(await share(owner.h, made.id)).toBe(first);
    const on = await get(owner.h, made.id);
    expect(on).toEqual({ ...before, share: { token: first, shared_at: expect.any(Number) as number } });

    const viewer = await person();
    expect((await open(viewer.h, first)).status).toBe(200);
    const second = await share(owner.h, made.id, { renew: true });
    expect(second).not.toBe(first);
    await closed(viewer.h, first);
    expect((await open(viewer.h, second)).status).toBe(200);

    for (let i = 0; i < 2; i++) expect((await call('DELETE', `${SETS}/${made.id}/share`, { headers: owner.h })).status).toBe(204);
    await closed(viewer.h, second);
    expect(await get(owner.h, made.id)).toEqual(before);
    const third = await share(owner.h, made.id);
    expect([first, second]).not.toContain(third);
    await closed(viewer.h, second);
  });

  it('is only the owner’s: others get 404 on the set and cannot turn its link on or off', async () => {
    const { owner, id, token, other } = await shared();
    expect((await call('GET', `${SETS}/${id}`, { headers: other.h })).status).toBe(404);
    expect((await call('POST', `${SETS}/${id}/share`, { headers: other.h, body: { renew: true } })).status).toBe(404);
    expect((await call('DELETE', `${SETS}/${id}/share`, { headers: other.h })).status).toBe(404);
    expect((await get(owner.h, id)).share?.token).toBe(token);
    expect((await call('POST', OPEN, { body: { token } })).status).toBe(401);
    expect((await call('POST', SAVE, { body: { token } })).status).toBe(401);
  });
});

describe('shared question sets: behind the link', () => {
  it('shows the questions without a trace of the answers, and the owner’s name but not their address', async () => {
    const { owner, id, token, other } = await shared();
    const res = await open(other.h, token);
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    const text = await res.text();
    const items = (await get(owner.h, id)).items;
    expect(JSON.parse(text)).toEqual({
      mine: false,
      id,
      title: 'Midterm',
      item_count: 3,
      updated_at: expect.any(Number) as number,
      owner: { id: owner.u.id, display_name: nameOf(owner) },
      items: [
        {
          id: items[0]?.id,
          type: 'single',
          prompt: 'Tallest?',
          media_file_id: null,
          options: [
            { id: '1', label: 'Yushan', media_file_id: null },
            { id: '2', label: 'Xueshan', media_file_id: null },
          ],
          allow_other: true,
          tags: ['geo'],
          chapter: 'Ch 1',
          has_answer: true,
        },
        {
          id: items[1]?.id,
          type: 'multi',
          prompt: 'Poll?',
          media_file_id: null,
          options: [
            { id: '1', label: 'a', media_file_id: null },
            { id: '2', label: 'b', media_file_id: null },
          ],
          allow_other: false,
          tags: [],
          chapter: null,
          has_answer: false,
        },
        {
          id: items[2]?.id,
          type: 'text',
          prompt: 'Capital?',
          media_file_id: null,
          options: [],
          allow_other: false,
          tags: [],
          chapter: null,
          has_answer: true,
        },
      ],
      pictures: { expires_in: 300, urls: {} },
    });
    for (const secret of ['is_correct', 'mixed up', 'Taipei City', owner.u.email, token]) expect(text).not.toContain(secret);
  });

  it('tells the owner it is their own, and saves them nothing', async () => {
    const { owner, id, token } = await shared();
    expect(await (await open(owner.h, token)).json()).toEqual({ mine: true, id });
    expect(await errCode(await save(owner.h, token))).toBe('qset.errShareNotFound');
    expect(await list(owner.h)).toHaveLength(1);
  });

  it('wrong and malformed links get the one 404, on both routes; no body is a validation error', async () => {
    const { token, other } = await shared();
    for (const wrong of ['', 'x', `${token}x`, token.slice(1), `${token.slice(0, -1)}%`, 'A'.repeat(43), `' OR 1=1 --`])
      await closed(other.h, wrong);
    expect((await call('POST', OPEN, { headers: other.h, body: {} })).status).toBe(400);
    expect((await call('POST', OPEN, { headers: other.h, body: { token: 'x'.repeat(201) } })).status).toBe(400);
  });

  it('stops for a block in either direction and works again once it is lifted', async () => {
    const { owner, token, other } = await shared();
    for (const [a, b] of [
      [owner, other],
      [other, owner],
    ] as const) {
      expect((await call('POST', '/me/blocks', { headers: a.h, body: { user_id: b.u.id } })).status).toBe(204);
      await closed(other.h, token);
      expect((await open((await person()).h, token)).status).toBe(200);
      expect((await call('DELETE', `/me/blocks/${b.u.id}`, { headers: a.h })).status).toBe(204);
      expect((await open(other.h, token)).status).toBe(200);
    }
  });

  it('stops when the owner is banned, switched off or gone', async () => {
    const { owner, token, other } = await shared();
    for (const column of ['is_banned', 'is_active'] as const) {
      const [off, on] = column === 'is_banned' ? [1, 0] : [0, 1];
      await d1.prepare(`UPDATE users SET ${column} = ? WHERE id = ?`).bind(off, owner.u.id).run();
      await closed(other.h, token);
      await d1.prepare(`UPDATE users SET ${column} = ? WHERE id = ?`).bind(on, owner.u.id).run();
      expect((await open(other.h, token)).status).toBe(200);
    }
    const copy = await (await save(other.h, token)).json<Full>();
    expect((await call('DELETE', '/me', { headers: owner.h })).status).toBe(204);
    await closed(other.h, token);
    // What was saved is theirs.
    expect((await get(other.h, copy.id)).items).toHaveLength(3);
  });

  it('ends with the set, and follows it when accounts are merged', async () => {
    const x = await shared();
    const keep = await person();
    await mergeData(env, keep.u.id, x.owner.u.id, {});
    expect(await (await open(x.other.h, x.token)).json()).toMatchObject({ owner: { id: keep.u.id } });
    expect((await call('DELETE', `${SETS}/${x.id}`, { headers: keep.h })).status).toBe(204);
    await closed(x.other.h, x.token);
  });
});

describe('shared question sets: saving a copy', () => {
  it('is a whole set of one’s own, without the owner’s results or link, and neither side changes the other', async () => {
    const { owner, id, token, other } = await shared();
    const original = await get(owner.h, id);
    const progress = { [original.items[0]?.id as string]: { last_correct: false, wrong_count: 3, at: Date.now() } };
    expect((await call('PUT', `${SETS}/${id}/progress`, { headers: owner.h, body: { items: progress } })).status).toBe(204);

    const res = await save(other.h, token);
    expect(res.status).toBe(201);
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    const made = await res.json<Full>();
    expect(made).toEqual({
      id: expect.not.stringMatching(id) as string,
      title: 'Midterm',
      item_count: 3,
      bytes: original.bytes,
      rev: 0,
      created_at: expect.any(Number) as number,
      updated_at: expect.any(Number) as number,
      clear_at: null,
    });
    const copy = await get(other.h, made.id);
    expect(copy).toEqual({
      ...made,
      items: original.items,
      progress: {},
      history: [],
      share: null,
      pictures: { expires_in: 300, urls: {} },
    });
    const row = await d1.prepare('SELECT progress_json, share_token, shared_at FROM question_sets WHERE id = ?').bind(made.id).first();
    expect(row).toEqual({ progress_json: null, share_token: null, shared_at: null });

    // The owner edits and stops sharing: the copy stays as it was; editing the copy leaves the original alone.
    expect((await call('PATCH', `${SETS}/${id}`, { headers: owner.h, body: { rev: 0, title: 'New', items: [] } })).status).toBe(200);
    expect((await call('DELETE', `${SETS}/${id}/share`, { headers: owner.h })).status).toBe(204);
    expect(await get(other.h, made.id)).toEqual(copy);
    expect((await call('PATCH', `${SETS}/${made.id}`, { headers: other.h, body: { rev: 0, title: 'Mine' } })).status).toBe(200);
    expect(await get(owner.h, id)).toMatchObject({ title: 'New', item_count: 0 });
  });

  it('two at once cannot pass the number of sets', async () => {
    const { token, other } = await shared();
    await fill(other.u, POLICY.QUESTION_SETS_MAX - 1);
    const all = await Promise.all([1, 2, 3].map(() => save(other.h, token)));
    expect(all.map((r) => r.status).sort()).toEqual([201, 409, 409]);
    const refused = all.find((r) => r.status === 409) as Response;
    expect(await refused.json()).toEqual({ error: { code: 'qset.errTooMany', max: POLICY.QUESTION_SETS_MAX } });
    expect(await list(other.h)).toHaveLength(POLICY.QUESTION_SETS_MAX);
  });

  it('two at once cannot both take the last room; a create at the same time waits its turn too', async () => {
    const { owner, id, token, other } = await shared();
    const { bytes } = await get(owner.h, id);
    const total = POLICY.QUESTION_SETS_TOTAL_MAX_BYTES;
    await fill(other.u, 1, total - bytes);
    const all = await Promise.all([
      save(other.h, token),
      save(other.h, token),
      call('POST', SETS, { headers: other.h, body: { title: 'S', items: ITEMS } }),
    ]);
    expect(all.map((r) => r.status).sort()).toEqual([201, 409, 409]);
    const refused = all.find((r) => r.status === 409) as Response;
    expect(await refused.json()).toEqual({ error: { code: 'qset.errStorageFull', max_bytes: total, used_bytes: total } });
  });

  it('a closed link is said to be closed even when there is no room', async () => {
    const { owner, id, token, other } = await shared();
    await fill(other.u, POLICY.QUESTION_SETS_MAX);
    await call('DELETE', `${SETS}/${id}/share`, { headers: owner.h });
    expect(await errCode(await save(other.h, token))).toBe('qset.errShareNotFound');
  });

  it('a resend with the same Idempotency-Key gives the first copy back, also after the link was turned off; another link is refused', async () => {
    const x = await shared();
    const y = await shared();
    const key = { 'Idempotency-Key': crypto.randomUUID() };
    const first = await save(x.other.h, x.token, key);
    expect(first.status).toBe(201);
    await call('DELETE', `${SETS}/${x.id}/share`, { headers: x.owner.h });
    const again = await save(x.other.h, x.token, key);
    expect(again.headers.get('Idempotent-Replayed')).toBe('true');
    expect(await again.json()).toEqual(await first.json());
    expect(await errCode(await save(x.other.h, y.token, key))).toBe('common.errIdempotencyMismatch');
    expect(await list(x.other.h)).toHaveLength(1);
    // Without a key every save is a copy.
    await save(x.other.h, y.token);
    await save(x.other.h, y.token);
    expect(await list(x.other.h)).toHaveLength(3);
    const stored = await d1
      .prepare("SELECT string_agg(k::text, ' ') AS t FROM idempotency_keys k WHERE user_id = ?")
      .bind(x.other.u.id)
      .first<{ t: string }>();
    expect(stored?.t).toContain('Midterm');
    expect(stored?.t).not.toContain(x.token);
  });

  it('few statements: one to look, one to share, five to save', async () => {
    const { owner, id, token, other } = await shared();
    const count = async (send: () => Promise<Response>) => {
      let n = 0;
      setQueryProbe({ query: () => undefined, batch: () => undefined, sent: () => n++ });
      expect((await send()).status).toBeLessThan(300);
      setQueryProbe(undefined);
      return n;
    };
    // Each includes the sign-in read.
    expect(await count(() => open(other.h, token))).toBe(2);
    expect(await count(() => call('POST', `${SETS}/${id}/share`, { headers: owner.h, body: {} }))).toBe(2);
    // auth, BEGIN, lock, insert, COMMIT
    expect(await count(() => save(other.h, token))).toBe(5);
  });
});

describe('shared question sets: the token stays secret', () => {
  it('is in no log line, whatever the answer, nor in the metrics', async () => {
    const { owner, id, token, other } = await shared();
    const lines: string[] = [];
    for (const m of ['log', 'info', 'warn', 'error', 'debug'] as const)
      vi.spyOn(console, m).mockImplementation((...a: unknown[]) => void lines.push(a.map(String).join(' ')));
    vi.spyOn(Math, 'random').mockReturnValue(0);
    const points: string[] = [];
    const dataset = { writeDataPoint: (p: unknown) => void points.push(JSON.stringify(p)) };
    const e = testEnv(
      Object.fromEntries(
        Object.keys(env)
          .filter((k) => /_(EVENTS|METRICS)$/.test(k))
          .map((k) => [k, dataset]),
      ),
    );
    const post = (path: string, h: H, body: unknown) => call('POST', path, { headers: h, body, env: e });
    expect((await post(OPEN, other.h, { token })).status).toBe(200);
    expect((await post(SAVE, other.h, { token })).status).toBe(201);
    expect((await call('GET', `${SETS}/${id}`, { headers: owner.h, env: e })).status).toBe(200);
    expect((await post(`${SETS}/${id}/share`, owner.h, {})).status).toBe(200);
    const wrong = `${token.slice(0, -4)}AAAA`;
    expect((await post(OPEN, other.h, { token: wrong })).status).toBe(404);
    // The database refuses the read: 500, with the failed query in the log.
    setQueryProbe({
      query: (q) => {
        if (q.includes('share_token')) throw new Error('refused');
      },
      batch: () => undefined,
    });
    const failed = await post(OPEN, other.h, { token });
    setQueryProbe(undefined);
    expect(failed.status).toBe(500);
    expect(await failed.text()).not.toContain(token);
    expect(points.length).toBeGreaterThan(0);
    const all = [...lines, ...points].join('\n');
    expect(all).toContain('/api/v1/shared-question-sets/open');
    expect(all).toContain('qset.errShareNotFound');
    expect(all).toContain('common.errInternal');
    expect(all).not.toContain(token.slice(0, 20));
  });

  it('a real database error does not name it either', async () => {
    const { other, token } = await shared();
    const lines: string[] = [];
    for (const m of ['log', 'warn', 'error'] as const)
      vi.spyOn(console, m).mockImplementation((...a: unknown[]) => void lines.push(a.map(String).join(' ')));
    await d1.prepare('ALTER TABLE user_blocks RENAME TO user_blocks_away').run();
    try {
      for (const send of [open, save]) {
        const res = await send(other.h, token);
        expect(res.status).toBe(500);
        expect(await res.text()).not.toContain(token);
      }
    } finally {
      await d1.prepare('ALTER TABLE user_blocks_away RENAME TO user_blocks').run();
    }
    expect(lines.join('\n')).toContain('common.errInternal');
    expect(lines.join('\n')).not.toContain(token);
  });

  it('a data export says the set is shared, not how', async () => {
    const { owner, token } = await shared();
    const text = await (await call('POST', '/me/data-export', { headers: owner.h })).text();
    expect((JSON.parse(text) as { question_sets: unknown[] }).question_sets).toEqual([
      expect.objectContaining({ title: 'Midterm', shared: true }),
    ]);
    expect(text).not.toContain(token);
  });

  it('looks and saves are limited together per person, wrong links included', async () => {
    const { token, other } = await shared();
    const keys: string[] = [];
    const limiter = {
      limit: ({ key }: { key: string }) => {
        keys.push(key);
        return Promise.resolve({ success: keys.filter((k) => k === key).length <= 2 });
      },
    };
    const names = Object.keys(env).filter((k) => /^UNICOU_(LIMIT_\d+_PER_MIN|API_.*LIMIT|CACHE_BYPASS_LIMIT)$/.test(k));
    const always = { limit: () => Promise.resolve({ success: true }) };
    const e = testEnv({
      ...(Object.fromEntries(names.map((k) => [k, k === 'UNICOU_LIMIT_30_PER_MIN' ? limiter : always])) as Partial<Env>),
      RATE_LIMIT_IN_TEST: '1',
    });
    const go = (path: string, t: string) => call('POST', path, { headers: other.h, body: { token: t }, env: e });
    expect((await go(OPEN, 'wrong')).status).toBe(404);
    expect((await go(OPEN, 'A'.repeat(43))).status).toBe(404);
    expect((await go(OPEN, token)).status).toBe(429);
    expect((await go(SAVE, token)).status).toBe(429);
    expect(new Set(keys)).toEqual(new Set([`shared-question-sets:u:${other.u.id}`]));
  });
});

describe('shared question sets: reports', () => {
  const report = (h: H, id: string, reason = 'inappropriate') =>
    call('POST', '/reports', { headers: h, body: { kind: 'question_set', target_id: id, reason, note: 'look' } });
  const admin = async () => bearer(await createUser({ role: 'admin' }));
  interface Row {
    id: string;
    kind: string;
    target_id: string;
    target: unknown;
    snapshot?: string;
    items?: unknown;
  }
  const rowsOf = async (h: H, id: string) =>
    (await (await call('GET', '/admin/reports?kind=question_set&limit=100', { headers: h })).json<{ results: Row[] }>()).results.filter(
      (r) => r.target_id === id,
    );

  it('a platform admin sees whose set it is and its questions as they were, even after an edit or a deletion', async () => {
    const { owner, id, token, other } = await shared();
    // Turned off since: whoever saw it can still report it.
    await call('DELETE', `${SETS}/${id}/share`, { headers: owner.h });
    expect((await report(other.h, id)).status).toBe(204);
    expect((await report(other.h, id)).status).toBe(204);
    const h = await admin();
    const rows = await rowsOf(h, id);
    expect(rows).toHaveLength(1);
    const target = {
      title: 'Midterm',
      item_count: 3,
      shared: false,
      removed: false,
      owner: { id: owner.u.id, display_name: nameOf(owner) },
    };
    expect(rows[0]).toMatchObject({ kind: 'question_set', reason: 'inappropriate', note: 'look', course_id: null, target });
    // The list stays small, and says nothing about who reported.
    for (const absent of ['snapshot', 'items', 'owner_id', other.u.id, token]) expect(JSON.stringify(rows[0])).not.toContain(`"${absent}"`);

    const one = async () => (await call('GET', `/admin/reports/${rows[0]?.id}`, { headers: h })).json<Row>();
    const text =
      'Midterm\n1. Tallest?\n  [Ch 1, geo]\n  - Yushan\n  - Xueshan (mixed up)\n2. Poll?\n  - a\n  - b\n3. Capital?\n  = Taipei / Taipei City';
    expect(await one()).toMatchObject({ target, snapshot: text, items: (await get(owner.h, id)).items });
    await call('PATCH', `${SETS}/${id}`, { headers: owner.h, body: { rev: 0, title: 'Clean', items: [] } });
    expect(await one()).toMatchObject({ target: { title: 'Clean' }, snapshot: text, items: [] });
    await call('DELETE', `${SETS}/${id}`, { headers: owner.h });
    expect(await one()).toMatchObject({
      target: { title: null, removed: true, shared: false, owner: { id: owner.u.id, display_name: nameOf(owner) } },
      snapshot: text,
      items: null,
    });
    expect((await call('GET', `/admin/reports/${rows[0]?.id}`, { headers: other.h })).status).toBe(403);
    expect((await call('GET', `/admin/reports/${uuidv7()}`, { headers: h })).status).toBe(404);

    expect((await call('POST', `/admin/reports/${rows[0]?.id}/resolve`, { headers: h })).status).toBe(204);
    expect(await rowsOf(h, id)).toEqual([]);
  });

  it('a platform admin turns the link of a reported set off: audited, once, and only for a reported set', async () => {
    const { owner, id, token, other } = await shared();
    const reader = await person();
    expect((await save(reader.h, token)).status).toBe(201);
    expect((await report(other.h, id)).status).toBe(204);
    const adminUser = await createUser({ role: 'admin' });
    const h = await bearer(adminUser);
    const rid = String((await rowsOf(h, id))[0]?.id);
    const before = await get(owner.h, id);

    expect((await call('DELETE', `/admin/reports/${rid}/share`, { headers: other.h })).status).toBe(403);
    expect((await open(other.h, token)).status).toBe(200);
    // Twice is fine, and counts once.
    for (let i = 0; i < 2; i++) expect((await call('DELETE', `/admin/reports/${rid}/share`, { headers: h })).status).toBe(204);
    expect(await errCode(await open(other.h, token))).toBe('qset.errShareNotFound');
    expect(await errCode(await save(other.h, token))).toBe('qset.errShareNotFound');
    // The set itself and the copy somebody saved are untouched.
    expect(await get(owner.h, id)).toEqual({ ...before, share: null });
    expect(await list(reader.h)).toHaveLength(1);
    const audits = await d1
      .prepare(`SELECT actor_id, target_type, details_json FROM audit_events WHERE action = 'admin.question_set_unshare' AND target_id = ?`)
      .bind(id)
      .all<{ details_json: string }>();
    expect(audits.results).toEqual([
      { actor_id: adminUser.id, target_type: 'question_set', details_json: JSON.stringify({ report_id: rid }) },
    ]);
    // The report stays open until it is marked handled.
    expect((await rowsOf(h, id))[0]).toMatchObject({ target: { shared: false, removed: false } });

    // The owner may share again: a new link, the old one stays dead.
    const again = await share(owner.h, id);
    expect(again).not.toBe(token);
    expect((await open(other.h, token)).status).toBe(404);

    // A deleted set, a report of something else and no report at all.
    await call('DELETE', `${SETS}/${id}`, { headers: owner.h });
    expect((await call('DELETE', `/admin/reports/${rid}/share`, { headers: h })).status).toBe(404);
    await call('POST', '/reports', { headers: other.h, body: { kind: 'user', target_id: owner.u.id, reason: 'spam' } });
    const row = await d1
      .prepare(`SELECT id FROM content_reports WHERE kind = 'user' AND target_id = ?`)
      .bind(owner.u.id)
      .first<{ id: string }>();
    expect((await call('DELETE', `/admin/reports/${row?.id}/share`, { headers: h })).status).toBe(404);
    expect((await call('DELETE', `/admin/reports/${uuidv7()}/share`, { headers: h })).status).toBe(404);
  });

  it('is not for a set that was never shared, one’s own, or none', async () => {
    const owner = await person();
    const other = await person();
    const made = await (await call('POST', SETS, { headers: owner.h, body: { title: 'S' } })).json<Full>();
    expect((await report(other.h, made.id)).status).toBe(404);
    await share(owner.h, made.id);
    expect((await report(owner.h, made.id)).status).toBe(404);
    expect((await report(other.h, uuidv7())).status).toBe(404);
  });

  it('keeps a bounded text, moves with a merge and goes with the owner’s account', async () => {
    const long = Array.from({ length: 30 }, () => ({ type: 'text', prompt: '題'.repeat(2000) }));
    const { owner, id, other } = await shared(long);
    expect((await report(other.h, id)).status).toBe(204);
    const keep = await person();
    await mergeData(env, keep.u.id, owner.u.id, {});
    const row = () => d1.prepare('SELECT owner_id, length(snapshot) AS n FROM content_reports WHERE target_id = ?').bind(id).first();
    expect(await row()).toEqual({ owner_id: keep.u.id, n: POLICY.REPORT_SNAPSHOT_MAX_CHARS });
    // The set is deleted first; its text in the report goes with the account all the same.
    await call('DELETE', `${SETS}/${id}`, { headers: keep.h });
    expect((await call('DELETE', '/me', { headers: keep.h })).status).toBe(204);
    expect(await row()).toBeNull();
  });
});
