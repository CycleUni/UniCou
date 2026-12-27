import { d1 } from '../pg';
/** Home hints (homeHints.ts): what a course tells members who are NOT in its socket, over the Home socket (`home.hint`). */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { HomeHintQueue, homeHintsFor, type HomeHintSpec } from '../../src/durable-objects/live/homeHints';
import { createDb } from '../../src/db';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { bearer, createUser, type TestUser } from '../helpers/fixtures';
import { connect, liveCourse, openSocket, type LiveCourse } from '../helpers/live';

const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));
const WINDOW = POLICY.LIVE_HOME_HINT_WINDOW_MS + 600;
const idem = () => ({ 'Idempotency-Key': crypto.randomUUID() });
type Data = Record<string, unknown>;
type Hint = Data & { kind: string; n: number; id: string; course_id: string };

/** A Home socket (the presence mark is set by the ticket route's connect, as in production). */
async function home(user: TestUser) {
  const t = await call('POST', '/me/live/ticket', { headers: await bearer(user) });
  const { ticket } = await t.json<{ ticket: string }>();
  const { socket } = await openSocket('/me/live/ws', ticket);
  if (socket === null) throw new Error('no home socket');
  socket.send('hello', {});
  await socket.next('snapshot');
  return socket;
}

type HomeSock = Awaited<ReturnType<typeof home>>;
const hints = (s: HomeSock) => s.messages.filter((m) => m.type === 'home.hint').flatMap((m) => (m.data as { hints: Hint[] }).hints);
const frames = (s: HomeSock) => s.messages.filter((m) => m.type === 'home.hint');
// A hint carries a title and a count, never a body. The same socket also carries notification.created
// frames, whose item is the recipient's own inbox row (body included, stored capped at 500 chars) so the
// App can insert it without a re-read; the no-body rule is therefore checked on the hint frames only.
const hintText = (s: HomeSock) => JSON.stringify(frames(s));

/** A whole window, and then until `n` frames have come: on a busy machine the hint is later than the window says. */
async function heard(s: HomeSock, n: number) {
  await wait(WINDOW);
  for (let i = 0; i < 100 && frames(s).length < n; i++) await wait(100);
}

async function inCourse(lc: LiveCourse, user: TestUser) {
  const s = (await connect(lc, user)).socket;
  if (s === null) throw new Error('no course socket');
  s.send('hello', {});
  await s.next('snapshot');
  return s;
}

const as = async (u: TestUser) => ({ ...(await bearer(u)), ...idem() });

describe('home hints: announcements', () => {
  it('reach members outside the course socket (and no one else); not the author, not who is connected, not a stale mark', async () => {
    const lc = await liveCourse(4);
    const [away, inside, stale, none] = lc.students;
    if (!away || !inside || !stale || !none) throw new Error('students');
    const outsider = await createUser();
    const sAway = await home(away);
    const sInside = await home(inside);
    await inCourse(lc, inside); // has the course open: it hears the content event there
    const sStale = await home(stale);
    await d1.prepare('UPDATE users SET home_live_until = 1 WHERE id = ?').bind(stale.id).run();
    const sTeacher = await home(lc.teacher);
    const sOutsider = await home(outsider);
    const res = await call('POST', `/courses/${lc.cid}/announcements`, {
      body: { title: 'Room B2', body: 'long body that must not travel' },
      headers: { ...lc.staffHeaders, ...idem() },
    });
    const made = await res.json<{ id: string }>();
    expect(res.status).toBe(201);
    await heard(sAway, 1);
    expect(hints(sAway)).toEqual([
      expect.objectContaining({
        course_id: lc.cid,
        kind: 'announcement',
        op: 'create',
        n: 1,
        id: made.id,
        title: 'Room B2',
        author_id: lc.teacher.id,
      }),
    ]);
    expect(hintText(sAway)).not.toContain('long body');
    for (const s of [sInside, sStale, sTeacher, sOutsider]) expect(hints(s)).toEqual([]);
    expect(none.id).toBeTruthy();
  });

  it('an edit or a delete says nothing', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    const s = await home(st);
    const made = await (
      await call('POST', `/courses/${lc.cid}/announcements`, {
        body: { title: 'A', body: 'x' },
        headers: { ...lc.staffHeaders, ...idem() },
      })
    ).json<{ id: string; rev: number }>();
    await heard(s, 1);
    expect(hints(s)).toHaveLength(1);
    await call('PATCH', `/announcements/${made.id}`, { body: { rev: made.rev, body: 'y' }, headers: lc.staffHeaders });
    await call('DELETE', `/announcements/${made.id}`, { headers: lc.staffHeaders });
    await wait(WINDOW);
    expect(hints(s)).toHaveLength(1);
  });

  it('a hidden course hints no student (as GET /me/home lists nothing for them)', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    const s = await home(st);
    const t = await home(lc.teacher);
    await d1.prepare('UPDATE courses SET visible_to_students = 0 WHERE id = ?').bind(lc.cid).run();
    await call('POST', `/courses/${lc.cid}/announcements`, { body: { title: 'A', body: 'x' }, headers: { ...lc.staffHeaders, ...idem() } });
    await wait(WINDOW);
    expect(hints(s)).toEqual([]);
    // the teacher is the author here; a co-teacher would hear it
    expect(hints(t)).toEqual([]);
  });

  it('announcements of one window are ONE frame per person with a count', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    const s = await home(st);
    for (const title of ['one', 'two', 'three'])
      await call('POST', `/courses/${lc.cid}/announcements`, { body: { title, body: 'x' }, headers: { ...lc.staffHeaders, ...idem() } });
    await heard(s, 1);
    expect(frames(s)).toHaveLength(1);
    expect(hints(s)).toEqual([expect.objectContaining({ kind: 'announcement', n: 3, title: 'three' })]);
  });
});

describe('home hints: direct messages', () => {
  it("go to the thread's student or to course staff, never to another student", async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('students');
    const sa = await home(a);
    const sb = await home(b);
    const st = await home(lc.teacher);
    await call('PUT', `/courses/${lc.cid}/messages/open`, { body: { open: true }, headers: lc.staffHeaders });
    await call('POST', `/courses/${lc.cid}/messages/${a.id}`, { body: { body: 'secret to a' }, headers: await as(lc.teacher) });
    await heard(sa, 1);
    expect(hints(sa)).toEqual([expect.objectContaining({ kind: 'message', n: 1, student_id: a.id, author_id: lc.teacher.id })]);
    expect(hints(sb)).toEqual([]);
    expect(hints(st)).toEqual([]); // the sender
    expect(hintText(sa)).not.toContain('secret to a');
    // a answers: the staff hear it, b still hears nothing.
    await call('POST', `/courses/${lc.cid}/messages/${a.id}`, { body: { body: 'thanks' }, headers: await as(a) });
    await heard(st, 1);
    expect(hints(st)).toEqual([expect.objectContaining({ kind: 'message', n: 1, student_id: a.id, author_id: a.id })]);
    expect(hints(sb)).toEqual([]);
    expect(hints(sa)).toHaveLength(1);
  });
});

describe('home hints: replies', () => {
  it("reach the topic's author and earlier repliers only, as one counted frame; not the replier, not a blocker", async () => {
    const lc = await liveCourse(4);
    const [earlier, replier, bystander, blocker] = lc.students;
    if (!earlier || !replier || !bystander || !blocker) throw new Error('students');
    const topic = await (
      await call('POST', `/courses/${lc.cid}/discussions`, { body: { title: 'Week 3', body: '' }, headers: await as(lc.teacher) })
    ).json<{ id: string }>();
    await call('POST', `/discussions/${topic.id}/replies`, { body: { body: 'hi' }, headers: await as(earlier) });
    await call('POST', `/discussions/${topic.id}/replies`, { body: { body: 'me too' }, headers: await as(blocker) });
    await d1.prepare('INSERT INTO user_blocks (blocker_id, blocked_id, created_at) VALUES (?, ?, ?)').bind(blocker.id, replier.id, 1).run();
    const socks = {
      teacher: await home(lc.teacher),
      earlier: await home(earlier),
      replier: await home(replier),
      bystander: await home(bystander),
      blocker: await home(blocker),
    };
    await heard(socks.teacher, 1); // the earlier replies' own window is over
    for (const s of Object.values(socks)) s.messages.length = 0;
    for (const i of [1, 2, 3])
      await call('POST', `/discussions/${topic.id}/replies`, { body: { body: `r${i}` }, headers: await as(replier) });
    for (const who of ['teacher', 'earlier'] as const) await heard(socks[who], 1);
    for (const who of ['teacher', 'earlier'] as const) {
      expect(frames(socks[who])).toHaveLength(1);
      expect(hints(socks[who])).toEqual([
        expect.objectContaining({ kind: 'discussion', id: topic.id, n: 3, title: 'Week 3', author_id: replier.id }),
      ]);
    }
    for (const who of ['replier', 'bystander', 'blocker'] as const) expect(hints(socks[who])).toEqual([]);
    expect(hintText(socks.teacher)).not.toContain('r1');
    expect(hintText(socks.earlier)).not.toContain('r1');
  });

  it('a new topic hints nobody (too much volume)', async () => {
    const lc = await liveCourse(1);
    const [b] = lc.students;
    if (!b) throw new Error('students');
    const sb = await home(b);
    await call('POST', `/courses/${lc.cid}/discussions`, { body: { title: 'T', body: '' }, headers: await as(lc.teacher) });
    await wait(WINDOW);
    expect(hints(sb)).toEqual([]);
  });
});

describe('home hints: assignments', () => {
  it('a published assignment and a new due date reach students (not staff); a draft says nothing until published', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    const s = await home(st);
    const t = await home(lc.teacher);
    const draft = await (
      await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'HW1', body: '', status: 'draft' }, headers: lc.staffHeaders })
    ).json<{ id: string; rev: number }>();
    await wait(WINDOW);
    expect(hints(s)).toEqual([]);
    const pub = await (
      await call('PATCH', `/assignments/${draft.id}`, {
        body: { rev: draft.rev, status: 'published', due_at: 5_000_000_000_000 },
        headers: lc.staffHeaders,
      })
    ).json<{ rev: number }>();
    await heard(s, 1);
    expect(hints(s)).toEqual([
      expect.objectContaining({ kind: 'assignment', op: 'create', id: draft.id, title: 'HW1', due_at: 5_000_000_000_000 }),
    ]);
    await call('PATCH', `/assignments/${draft.id}`, { body: { rev: pub.rev, due_at: 5_000_000_100_000 }, headers: lc.staffHeaders });
    await heard(s, 2);
    expect(hints(s).at(-1)).toMatchObject({ kind: 'assignment', op: 'due', due_at: 5_000_000_100_000 });
    expect(hints(t)).toEqual([]);
  });

  it('a student inside the course gets assignment.changed there and no hint on Home', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    const s = await home(st);
    const c = await inCourse(lc, st);
    await call('POST', `/courses/${lc.cid}/assignments`, {
      body: { title: 'HW', body: '', status: 'published' },
      headers: lc.staffHeaders,
    });
    expect((await c.next('assignment.changed')).data).toMatchObject({ op: 'create', title: 'HW' });
    await wait(WINDOW);
    expect(hints(s)).toEqual([]);
  });
});

describe('home hints: cost guards', () => {
  it('no alarm and no storage write: the object may sleep', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    await home(st);
    const state = () =>
      runInDurableObject(lc.stub, (_o, s) => ({
        events: s.storage.sql.exec<{ c: number }>('SELECT COUNT(*) AS c FROM events').one().c,
        alarm: s.storage.getAlarm(),
      }));
    const before = await state();
    await call('POST', `/courses/${lc.cid}/announcements`, { body: { title: 'A', body: 'x' }, headers: { ...lc.staffHeaders, ...idem() } });
    expect(await state()).toEqual(before);
    await wait(WINDOW);
    expect(await state()).toEqual(before);
  });

  it('the Worker makes no extra Durable Object call for the hint (it rides on contentEvent)', async () => {
    const lc = await liveCourse(1);
    const ns = env.UNICOU_COURSE_LIVE;
    let gets = 0;
    const counted = {
      idFromName: (n: string) => ns.idFromName(n),
      get: (id: DurableObjectId) => {
        gets++;
        return ns.get(id);
      },
    } as unknown as typeof ns;
    const { testEnv } = await import('../helpers/app');
    await call('POST', `/courses/${lc.cid}/announcements`, {
      body: { title: 'A', body: 'x' },
      headers: { ...lc.staffHeaders, ...idem() },
      env: testEnv({ UNICOU_COURSE_LIVE: counted }),
    });
    expect(gets).toBe(1);
  });

  it('a window costs one recipient statement (two with the topic lookup, one more for blocks), however many hints', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('students');
    await d1
      .prepare('UPDATE users SET home_live_until = ? WHERE id = ?')
      .bind(Date.now() + 1e12, a.id)
      .run();
    const q = new HomeHintQueue();
    const spec = (over: Partial<HomeHintSpec>): HomeHintSpec => ({ kind: 'announcement', to: 'members', op: 'create', id: 'x', ...over });
    for (let i = 0; i < 20; i++) q.add(spec({ id: `a${i}`, authorId: lc.teacher.id }));
    expect(q.size).toBe(1); // folded
    const db = createDb(env.UNICOU_DB);
    let selects = 0;
    const counting = new Proxy(db, {
      get(t, p, r) {
        if (p === 'select') selects++;
        return Reflect.get(t, p, r) as unknown;
      },
    });
    const out = await homeHintsFor(counting, lc.cid, q.take(), new Set(), 0);
    expect(selects).toBe(1);
    expect(out.get(a.id)).toEqual([expect.objectContaining({ kind: 'announcement', n: 20, id: 'a19' })]);
    expect(out.has(b.id)).toBe(false);
  });

  it('over LIVE_HOME_FANOUT_MAX people the hint is dropped, not truncated; at the cap it is sent', async () => {
    const lc = await liveCourse(0);
    const total = POLICY.LIVE_HOME_FANOUT_MAX + 1;
    await d1
      .prepare(
        `INSERT INTO users (id, email, display_name, role, admin_scope, is_active, is_banned, token_version, created_at, updated_at, home_live_until)
         SELECT 'cap-' || ?1 || '-' || g, 'cap-' || ?1 || '-' || g || '@example.edu', 'S' || g, 'student', 'platform', 1, 0, 0, 1, 1, 9999999999999999
         FROM generate_series(1, ?2::int) g`,
      )
      .bind(lc.cid, total)
      .run();
    await d1
      .prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, joined_via, created_at)
         SELECT ?1, 'cap-' || ?1 || '-' || g, 'student', 'manual', 1 FROM generate_series(1, ?2::int) g`,
      )
      .bind(lc.cid, total)
      .run();
    const run = async () => {
      const q = new HomeHintQueue();
      q.add({ kind: 'announcement', to: 'members', op: 'create', id: 'a', authorId: lc.teacher.id });
      return homeHintsFor(createDb(env.UNICOU_DB), lc.cid, q.take(), new Set(), 0);
    };
    expect((await run()).size).toBe(0); // cap + 1 people
    await d1.prepare(`UPDATE users SET home_live_until = NULL WHERE id = 'cap-' || ?1 || '-1'`).bind(lc.cid).run();
    expect((await run()).size).toBe(POLICY.LIVE_HOME_FANOUT_MAX);
  });
});

describe('queue', () => {
  it('folds by kind, op, audience and topic; keeps the latest and counts', () => {
    const q = new HomeHintQueue();
    q.add({ kind: 'discussion', to: 'topic', op: 'create', id: 't1', authorId: 'u1', by: 'A' });
    q.add({ kind: 'discussion', to: 'topic', op: 'create', id: 't1', authorId: 'u2', by: 'B' });
    q.add({ kind: 'discussion', to: 'topic', op: 'create', id: 't2', authorId: 'u1' });
    const out = q.take();
    expect(out).toHaveLength(2);
    expect(out[0]).toMatchObject({ n: 2, spec: { by: 'B' } });
    expect([...(out[0]?.authors ?? [])]).toEqual(['u1', 'u2']);
    expect(q.size).toBe(0);
  });
});
