/**
 * Question sets nobody uses (SDD §22.97): what counts as a view, the notice after a year, the deletion 30 days later, and above all
 * what is never deleted: a set somebody viewed, one whose owner was not told, one of anybody but a student.
 */
import { d1 } from '../pg';
import { env } from 'cloudflare:workers';
import postgres from 'postgres';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { setQueryProbe, withDb } from '../../src/db';
import type { Env } from '../../src/env';
import { questionSetExpiry } from '../../src/jobs/questionSetExpiry';
import { uuidv7 } from '../../src/lib/ids';
import { POLICY } from '../../src/lib/policy';
import { DAY, setClock } from '../../src/lib/time';
import { mergeData } from '../../src/services/accounts/linking';
import { cleanupFiles } from '../../src/services/files/uploads';
import { call, errCode, fakeQueue, pushItems, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';

const SETS = '/me/question-sets';
const GRACE = POLICY.QUESTION_SET_CLEAR_GRACE;
const T0 = Date.UTC(2027, 5, 1, 23, 17);
interface Row {
  last_viewed_at: Date;
  clear_notified_at: Date | null;
  rev: number;
  updated_at: Date;
}

const item = (media: string | null = null) => ({
  type: 'single',
  prompt: 'Tallest?',
  media_file_id: media,
  options: [{ label: 'Yushan', is_correct: true }, { label: 'Xueshan' }],
});

/** A set last viewed `days` before `from`; `notified`: a notice pending since that many days. */
async function put(u: TestUser, days: number, o: { from?: number; notified?: number; title?: string; items?: unknown[] } = {}) {
  const from = o.from ?? T0;
  const id = uuidv7();
  const at = (d: number) => new Date(from - d * DAY).toISOString();
  await d1
    .prepare(
      `INSERT INTO question_sets (id, owner_id, title, items_json, item_count, bytes, created_at, updated_at, last_viewed_at, clear_notified_at)
       VALUES (?, ?, ?, ?::jsonb, 1, 2, ?, ?, ?, ?)`,
    )
    .bind(
      id,
      u.id,
      o.title ?? 'Old',
      JSON.stringify(
        o.items ?? [{ ...item(), id: uuidv7(), options: [], allow_other: false, correct_text: null, tags: [], chapter: null }],
      ),
      at(days),
      at(days),
      at(days),
      o.notified === undefined ? null : at(o.notified),
    )
    .run();
  return id;
}
const row = (id: string) =>
  d1.prepare('SELECT last_viewed_at, clear_notified_at, rev, updated_at FROM question_sets WHERE id = ?').bind(id).first<Row>();
const there = async (id: string) => (await row(id)) !== null;
const pending = async (id: string) => (await row(id))?.clear_notified_at?.getTime() ?? null;
const inbox = async (u: TestUser) =>
  (
    await d1
      .prepare(`SELECT title, body, link, created_at FROM notifications WHERE user_id = ? AND kind = 'question_set_expiring' ORDER BY id`)
      .bind(u.id)
      .all<{ title: string; body: string; link: string; created_at: number }>()
  ).results;
const setUser = (u: TestUser, set: string) => d1.prepare(`UPDATE users SET ${set} WHERE id = ?`).bind(u.id).run();

let restore: (() => void) | undefined;
/** The job as the cron runs it, `days` after T0. */
async function run(days = 0, e: Env = env) {
  restore = setClock(() => T0 + days * DAY);
  try {
    return await withDb(undefined, () => questionSetExpiry(e));
  } finally {
    restore();
    restore = undefined;
  }
}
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
const pause = () => new Promise((r) => setTimeout(r, 200));

beforeEach(async () => {
  await d1.prepare('DELETE FROM question_sets').run();
});
afterEach(() => {
  restore?.();
  setQueryProbe(undefined);
  vi.restoreAllMocks();
});

describe('question set expiry: notice and deletion', () => {
  it('tells the owner at 365 days, not at 364, once; and deletes 30 days later, not sooner', async () => {
    const u = await createUser();
    const [due, young] = [await put(u, 365, { title: 'Midterm' }), await put(u, 364)];
    expect(await run()).toEqual({ dropped: 0, cleared: 0, people: 1, noticed: 1, failed: 0, backlog: false });
    expect([await pending(due), await pending(young)]).toEqual([T0, null]);
    expect(await inbox(u)).toEqual([
      {
        title: '題目集將在 30 天後清除：Midterm',
        body: '已經一年沒有人使用。想保留的話，打開一次就可以。',
        link: '/questions?tab=sets',
        created_at: T0,
      },
    ]);
    // Again on the same day, and with the other set due the day after.
    expect(await run()).toMatchObject({ people: 0, noticed: 0, cleared: 0 });
    expect(await run(1)).toMatchObject({ people: 1, noticed: 1, cleared: 0 });
    expect(await inbox(u)).toHaveLength(2);

    expect(await run(29.99)).toMatchObject({ cleared: 0, people: 0 });
    expect(await there(due)).toBe(true);
    expect(await run(30)).toMatchObject({ cleared: 1 });
    expect([await there(due), await there(young)]).toEqual([false, true]);
    expect(await run(30)).toMatchObject({ cleared: 0 });
    expect(await inbox(u)).toHaveLength(2);
  });

  it('never deletes a set without a notice, however old, nor one viewed since the notice', async () => {
    const u = await createUser();
    const old = await put(u, 2000);
    expect(await run()).toMatchObject({ cleared: 0, noticed: 1 });
    expect(await pending(old)).toBe(T0);
    // Rows no view leaves behind: a view after the notice, or within the year, with the notice still there.
    const [since, within] = [await put(u, 366, { notified: 400 }), await put(u, 300, { notified: 301 })];
    expect(await run()).toMatchObject({ cleared: 0 });
    expect([await there(since), await there(within)]).toEqual([true, true]);
  });

  it('is one message per person, in their language, with the count when it is about several; the push opens a page every App knows', async () => {
    const [en, zh] = [await createUser({ locale: 'en' }), await createUser()];
    await put(en, 400, { title: 'Solo' });
    for (let i = 0; i < 60; i++) await put(zh, 400);
    const { sent, queue } = fakeQueue();
    const e = testEnv({ UNICOU_PUSH_QUEUE: queue, FCM_SERVICE_ACCOUNT: '{}' });
    expect(await run(0, e)).toMatchObject({ people: 2, noticed: 61 });
    expect((await inbox(en)).map((n) => n.title)).toEqual(['Question set to be deleted in 30 days: Solo']);
    expect((await inbox(zh)).map((n) => n.title)).toEqual(['60 份題目集將在 30 天後清除']);
    expect(pushItems(sent).map((i) => [i.user_id, i.inbox_kind, i.link])).toEqual(
      expect.arrayContaining([en, zh].map((u) => [u.id, 'question_set_expiring', '/notifications'])),
    );
  });

  it('works through more people and sets than one round takes', async () => {
    const people = await Promise.all(Array.from({ length: 30 }, () => createUser()));
    for (const u of people) await put(u, 400);
    expect(await run()).toMatchObject({ people: 30, noticed: 30, backlog: false });
    for (const u of people) expect(await inbox(u)).toHaveLength(1);
    const [first] = people as [TestUser];
    await d1
      .prepare(
        `INSERT INTO question_sets (id, owner_id, title, items_json, item_count, bytes, created_at, updated_at, last_viewed_at, clear_notified_at)
         SELECT gen_random_uuid()::text, ?, 'x', '[]', 0, 2, now(), now(), ?, ? FROM generate_series(1, ?::int)`,
      )
      .bind(first.id, new Date(T0 - 400 * DAY).toISOString(), new Date(T0).toISOString(), POLICY.CRON_BATCH_LIMIT + 5)
      .run();
    expect(await run(30)).toMatchObject({ cleared: 30 + POLICY.CRON_BATCH_LIMIT + 5, backlog: false });
  });

  it('a notice that cannot be written leaves nothing behind, does not stop the others, and is tried again', async () => {
    const [bad, good] = [await createUser(), await createUser()];
    const [a, b] = [await put(bad, 500), await put(good, 400)];
    await d1
      .prepare(
        `CREATE FUNCTION refuse_notice() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN
           IF NEW.user_id = '${bad.id}' THEN RAISE EXCEPTION 'refused'; END IF; RETURN NEW; END $$`,
      )
      .run();
    await d1.prepare('CREATE TRIGGER refuse_notice BEFORE INSERT ON notifications FOR EACH ROW EXECUTE FUNCTION refuse_notice()').run();
    try {
      expect(await run()).toMatchObject({ people: 1, noticed: 1, failed: 1 });
      expect([await pending(a), await pending(b)]).toEqual([null, T0]);
      expect(await run(30)).toMatchObject({ cleared: 1, failed: 1 });
      expect([await there(a), await there(b)]).toEqual([true, false]);
    } finally {
      await d1.prepare('DROP TRIGGER refuse_notice ON notifications').run();
      await d1.prepare('DROP FUNCTION refuse_notice()').run();
    }
    expect(await run(31)).toMatchObject({ people: 1, failed: 0, cleared: 0 });
    expect(await inbox(bad)).toHaveLength(1);
  });

  it('counts the 30 days from each message, also when the run takes long', async () => {
    const people = [await createUser(), await createUser(), await createUser()];
    const ids: string[] = [];
    for (const u of people) ids.push(await put(u, 400));
    let clock = T0;
    restore = setClock(() => (clock += 60_000));
    expect(await withDb(undefined, () => questionSetExpiry(env))).toMatchObject({ people: 3 });
    restore();
    const told = await Promise.all(people.map(async (u) => (await inbox(u))[0]?.created_at));
    expect(await Promise.all(ids.map(pending))).toEqual(told);
    expect(new Set(told).size).toBe(3);
  });

  it('writes counts to the log, no titles and no owners', async () => {
    const u = await createUser();
    await put(u, 400, { title: 'SECRET TITLE' });
    const lines: string[] = [];
    for (const m of ['log', 'info', 'warn', 'error'] as const)
      vi.spyOn(console, m).mockImplementation((...x: unknown[]) => void lines.push(x.join(' ')));
    await run();
    expect(lines.filter((l) => l.includes('question_sets.expiry'))).toHaveLength(1);
    expect(lines.join('\n')).not.toMatch(new RegExp(`SECRET TITLE|${u.id}`));
  });
});

describe('question set expiry: only students who can sign in', () => {
  it('never touches the sets of teachers and others', async () => {
    const ids: string[] = [];
    for (const role of ['teacher', 'ta', 'admin'] as const) {
      const u = await createUser({ role });
      ids.push(await put(u, 5000), await put(u, 5000, { notified: 4000 }));
    }
    expect(await run()).toMatchObject({ people: 0, cleared: 0, dropped: 3 });
    for (const id of ids) expect([await there(id), await pending(id)]).toEqual([true, null]);
  });

  it('the deletion itself checks the owner, for when there are more notices to drop than one run takes', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const ids: string[] = [];
    for (let i = 0; i < 25; i++) ids.push(await put(teacher, 395, { notified: 30 }));
    const policy = POLICY as unknown as Record<string, number>;
    const limit = POLICY.CRON_BATCH_LIMIT;
    policy.CRON_BATCH_LIMIT = 1;
    try {
      expect(await run()).toMatchObject({ dropped: 20, cleared: 0, backlog: true });
    } finally {
      policy.CRON_BATCH_LIMIT = limit;
    }
    for (const id of ids) expect(await there(id)).toBe(true);
  });

  it('drops the notice of an account that becomes a teacher; as a student again it gets a new one with the full time', async () => {
    const u = await createUser();
    const id = await put(u, 365);
    await run();
    await setUser(u, `role = 'teacher'`);
    expect(await run(30)).toMatchObject({ dropped: 1, cleared: 0 });
    await setUser(u, `role = 'student'`);
    expect(await run(31)).toMatchObject({ cleared: 0, noticed: 1 });
    expect(await run(60)).toMatchObject({ cleared: 0 });
    expect(await there(id)).toBe(true);
    expect(await run(61)).toMatchObject({ cleared: 1 });
  });

  it.each([
    ['is_banned = 1', 'is_banned = 0'],
    ['is_active = 0', 'is_active = 1'],
    ['deleted_at = 1', 'deleted_at = NULL'],
  ])('neither tells nor clears while %s, and starts over afterwards', async (off, on) => {
    const u = await createUser();
    const [told, untold] = [await put(u, 400, { notified: 29 }), await put(u, 400)];
    await setUser(u, off);
    expect(await run(1)).toMatchObject({ dropped: 1, cleared: 0, people: 0 });
    expect([await pending(told), await pending(untold)]).toEqual([null, null]);
    await setUser(u, on);
    expect(await run(200)).toMatchObject({ cleared: 0, people: 1, noticed: 2 });
  });

  it('a merge of two accounts drops the notice, which went to the inbox that is gone', async () => {
    const [keep, drop] = [await createUser(), await createUser()];
    const id = await put(drop, 365);
    await run();
    await mergeData(env, keep.id, drop.id, {});
    expect(await pending(id)).toBeNull();
    expect(await run(30)).toMatchObject({ cleared: 0, noticed: 1 });
    expect(await inbox(keep)).toHaveLength(1);
    expect(await there(id)).toBe(true);
  });
});

describe('question set expiry: what is a view', () => {
  // Requests run on the real clock: the rows are as old as they need to be.
  const now = Date.now();
  const recent = async (id: string) => {
    const r = (await row(id)) as Row;
    return r.last_viewed_at.getTime() > now - DAY / 2 && r.clear_notified_at === null;
  };
  const noticed = (u: TestUser, o: object = {}) => put(u, 390, { from: now, notified: 29, ...o });
  const json = async (res: Response) => res.json<Record<string, unknown>>();

  it('clear_at is in the metadata while a notice is pending; listing and looking at the share switch are no views', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const [id, fresh] = [await noticed(u), await put(u, 10, { from: now })];
    const before = await row(id);
    const { sets } = await (await call('GET', SETS, { headers: h })).json<{ sets: { id: string; clear_at: number | null }[] }>();
    const at = new Map(sets.map((s) => [s.id, s.clear_at]));
    expect([at.get(id), at.get(fresh)]).toEqual([now - 29 * DAY + GRACE, null]);
    expect(sets[0]).not.toHaveProperty('clear_notified_at');
    expect((await call('GET', `${SETS}/${id}/share`, { headers: h })).status).toBe(200);
    expect(await row(id)).toEqual(before);
  });

  it('opening it ends the notice at once and counts as no edit', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const id = await noticed(u);
    const before = (await row(id)) as Row;
    const set = await json(await call('GET', `${SETS}/${id}`, { headers: h }));
    expect(set.clear_at).toBeNull();
    for (const key of ['clear_notified_at', 'last_viewed_at']) expect(set).not.toHaveProperty(key);
    expect(await recent(id)).toBe(true);
    const after = (await row(id)) as Row;
    expect([after.rev, after.updated_at]).toEqual([before.rev, before.updated_at]);
    // The day the grace period ends.
    restore = setClock(() => now + 2 * DAY);
    expect(await withDb(undefined, () => questionSetExpiry(env))).toMatchObject({ cleared: 0, noticed: 0 });
    expect(await there(id)).toBe(true);
  });

  it('is written at most once a day', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const [today, yesterday] = [await put(u, 0.9, { from: now }), await put(u, 1.1, { from: now })];
    const before = await row(today);
    for (const id of [today, yesterday]) expect((await call('GET', `${SETS}/${id}`, { headers: h })).status).toBe(200);
    expect(await row(today)).toEqual(before);
    expect(await recent(yesterday)).toBe(true);
    const once = await row(yesterday);
    await call('GET', `${SETS}/${yesterday}`, { headers: h });
    expect(await row(yesterday)).toEqual(once);
  });

  it('never fails the request', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const [plain, pend] = [await put(u, 20, { from: now }), await noticed(u)];
    setQueryProbe({
      query: (q) => {
        if (/^update "question_sets"/i.test(q)) throw new Error('down');
      },
      batch: () => undefined,
    });
    for (const id of [plain, pend]) expect((await call('GET', `${SETS}/${id}`, { headers: h })).status).toBe(200);
  });

  it('every way the owner works with it', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const cid = await createCourse(await createUser({ role: 'teacher' }));
    await addMember(cid, u, 'ta');
    const stored = uuidv7();
    const items = [
      { ...item(), id: stored, options: [], type: 'text', allow_other: false, correct_text: null, tags: [], chapter: null },
      { ...item(), id: uuidv7(), options: [], type: 'text', allow_other: false, correct_text: null, tags: [], chapter: null },
    ];
    const ways: [string, string, unknown][] = [
      ['PATCH', '', { rev: 0, title: 'New' }],
      ['PATCH', '', { rev: 0, items: [item()] }],
      ['PUT', '', { title: 'Back', items: [item()] }],
      ['POST', '/items', { items: [item()] }],
      ['DELETE', '/items', { item_ids: [stored] }],
      ['PUT', '/progress', { items: {} }],
      ['POST', '/share', {}],
      ['POST', '/share', { renew: true }],
      ['POST', '/add-to-course', { course_id: cid, item_ids: [stored] }],
    ];
    for (const [method, path, body] of ways) {
      const id = await noticed(u, { items });
      const res = await call(method, `${SETS}/${id}${path}`, { headers: h, body });
      expect([method, path, res.ok]).toEqual([method, path, true]);
      if (method !== 'POST' || path === '/items') if (res.status !== 204) expect(await json(res)).toMatchObject({ clear_at: null });
      expect([method, path, await recent(id)]).toEqual([method, path, true]);
    }
  });

  it('somebody else opening or saving it through its link, with and without pictures; a refused try is none', async () => {
    const [owner, other] = [await createUser(), await createUser()];
    const h = await bearer(other);
    const pic = await picture(owner, now);
    const whole = (media: string | null) => [
      { ...item(media), id: uuidv7(), options: [], type: 'text', allow_other: false, correct_text: null, tags: [], chapter: null },
    ];
    for (const [path, media] of [
      ['open', null],
      ['save', null],
      ['save', pic],
    ] as const) {
      const id = await noticed(owner, { items: whole(media) });
      const token = `${uuidv7()}abcdefg`.replaceAll('-', '_');
      await d1.prepare('UPDATE question_sets SET share_token = ?, shared_at = now() WHERE id = ?').bind(token, id).run();
      expect((await call('POST', `/shared-question-sets/${path}`, { headers: h, body: { token: 'A'.repeat(43) } })).status).toBe(404);
      expect(await recent(id)).toBe(false);
      const res = await call('POST', `/shared-question-sets/${path}`, { headers: h, body: { token } });
      expect([path, res.status]).toEqual([path, path === 'open' ? 200 : 201]);
      const body = await json(res);
      expect(body).not.toHaveProperty('last_viewed_at');
      expect(body).not.toHaveProperty('clear_notified_at');
      expect([path, media, await recent(id)]).toEqual([path, media, true]);
      if (path === 'save') expect(await recent(body.id as string)).toBe(true);
    }
  });
});

describe('question set expiry: a view and the deletion at the same moment', () => {
  it('a view that is being written wins over the deletion that waits for it', async () => {
    const u = await createUser();
    const id = await put(u, 395, { notified: 30 });
    const tx = await transaction();
    await tx.run('UPDATE question_sets SET last_viewed_at = $1::timestamptz, clear_notified_at = NULL WHERE id = $2', [
      new Date(T0).toISOString(),
      id,
    ]);
    const job = run();
    await pause();
    await tx.commit();
    expect(await job).toMatchObject({ cleared: 0 });
    expect(await there(id)).toBe(true);
  });

  it('a view also wins over a notice that waits for it: no message, no date', async () => {
    const u = await createUser();
    const id = await put(u, 395);
    const tx = await transaction();
    await tx.run('UPDATE question_sets SET last_viewed_at = $1::timestamptz WHERE id = $2', [new Date(T0).toISOString(), id]);
    const job = run();
    await pause();
    await tx.commit();
    expect(await job).toMatchObject({ people: 0, noticed: 0, failed: 0 });
    expect([await pending(id), await inbox(u)]).toEqual([null, []]);
  });

  it('a set deleted while it is being opened is not shown', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const id = await put(u, 395, { from: Date.now(), notified: 30 });
    const tx = await transaction();
    await tx.run('DELETE FROM question_sets WHERE id = $1', [id]);
    const opening = call('GET', `${SETS}/${id}`, { headers: h });
    await pause();
    await tx.commit();
    const res = await opening;
    expect([res.status, await errCode(res)]).toEqual([404, 'common.errNotFound']);
  });
});

/** A stored picture. */
async function picture(u: TestUser, at: number) {
  const id = uuidv7();
  const key = `u/${u.id}/set_media/${id}`;
  await d1
    .prepare(
      `INSERT INTO files (id, owner_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at)
       VALUES (?, ?, 'set_media', ?, 'image/png', 1, 'committed', ?, ?)`,
    )
    .bind(id, u.id, key, at, at)
    .run();
  await env.UNICOU_R2_FILES.put(key, new Uint8Array([1]));
  return id;
}

describe('question set expiry: pictures', () => {
  it('go with the file cleanup afterwards; one that another set shows stays', async () => {
    const u = await createUser();
    const [alone, both] = [await picture(u, T0), await picture(u, T0)];
    const old = await put(u, 395, { notified: 30, items: [{ ...item(alone), options: [{ media_file_id: both }] }] });
    await put(u, 1, { items: [{ ...item(both), options: [] }] });
    expect(await run()).toMatchObject({ cleared: 1 });
    expect(await there(old)).toBe(false);
    restore = setClock(() => T0 + POLICY.UNREFERENCED_FILE_TTL + DAY);
    await cleanupFiles(env);
    const left = async (id: string) => [
      (await d1.prepare('SELECT id FROM files WHERE id = ?').bind(id).first()) !== null,
      (await env.UNICOU_R2_FILES.head(`u/${u.id}/set_media/${id}`)) !== null,
    ];
    expect([await left(alone), await left(both)]).toEqual([
      [false, false],
      [true, true],
    ]);
  });
});
