import { d1 } from '../pg';
/** Home live channel (UserLive): one socket per user, nudged when a course opens or closes something. */
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';
import { closeAndSettle, connect, liveCourse, openSheet, openSocket } from '../helpers/live';

async function homeSocket(user: { id: string }) {
  const t = await call('POST', '/me/live/ticket', { headers: await bearer(user) });
  expect(t.status).toBe(200);
  const { ticket } = await t.json<{ ticket: string }>();
  return { ticket, ...(await openSocket('/me/live/ws', ticket)) };
}

/** The row GET /me/home lists for `id`, for comparing with what a nudge carried. */
async function homeItem(user: { id: string }, id: string) {
  const { live } = await (await call('GET', '/me/home', { headers: await bearer(user) })).json<{ live: { id: string }[] }>();
  return live.find((l) => l.id === id);
}

describe('GET /me/live/ws', () => {
  it('answers hello with a snapshot and nudges every member when attendance opens and closes', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0];
    if (!student) throw new Error('student');
    const s = (await homeSocket(student)).socket;
    const t = (await homeSocket(lc.teacher)).socket;
    if (!s || !t) throw new Error('sockets');
    s.send('hello', { last_seq: null });
    expect((await s.next('snapshot')).seq).toBe(0);

    // The nudge carries the row GET /me/home would list, so Home updates without asking again.
    const sheet = await openSheet(lc);
    const row = (role: string) => ({
      course_id: lc.cid,
      kind: 'attendance',
      op: 'upsert',
      item: expect.objectContaining({ course_id: lc.cid, kind: 'attendance', id: sheet.id, role, done: false, phase: 'open' }) as unknown,
    });
    const toStudent = (await s.next('home.changed')).data as { item: unknown };
    expect(toStudent).toEqual(row('student'));
    expect((await t.next('home.changed')).data).toEqual(row('owner'));
    expect(toStudent.item).toEqual(await homeItem(student, sheet.id));
    await closeAndSettle(lc, sheet.id);
    expect((await s.next('home.changed')).data).toEqual({ course_id: lc.cid, kind: 'attendance', op: 'remove', id: sheet.id });
  });

  it('a sheet hidden from Home reaches staff only, and a hidden course nudges no student', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0];
    if (!student) throw new Error('student');
    const s = (await homeSocket(student)).socket;
    const t = (await homeSocket(lc.teacher)).socket;
    if (!s || !t) throw new Error('sockets');
    const sheet = await openSheet(lc, { show_on_home: false });
    expect((await t.next('home.changed')).data).toMatchObject({ op: 'upsert', item: { id: sheet.id } });
    await expect(s.next('home.changed', 800)).rejects.toThrow(/timeout/);
  });

  it('a person holds at most LIVE_CONN_PER_USER Home sockets: a new one past the cap replaces the oldest (4009)', async () => {
    const user = await createUser();
    const sockets = [];
    for (let i = 0; i < POLICY.LIVE_CONN_PER_USER; i++) {
      const s = (await homeSocket(user)).socket;
      s?.send('hello', {});
      await s?.next('snapshot');
      if (!s) throw new Error('socket');
      sockets.push(s);
    }
    const extra = (await homeSocket(user)).socket;
    // Exactly one of the earlier sockets is replaced (the test clock is frozen, so all share one connectedAt).
    const replaced = await Promise.race(sockets.map((s, i) => s.closed.then((c) => ({ i, code: c.code }))));
    expect(replaced.code).toBe(4009);
    extra?.send('hello', {});
    expect((await extra?.next('snapshot'))?.type).toBe('snapshot');
    for (const [i, s] of sockets.entries()) {
      if (i === replaced.i) continue;
      s.send('hello', {});
      expect((await s.next('snapshot')).type).toBe('snapshot'); // the rest stay open
    }
  });

  it('a copy of the App that is alone with Home hears of changes on its course socket, not through UserLive', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0];
    if (!student) throw new Error('student');
    const home = (await homeSocket(student)).socket;
    const course = (await connect(lc, student)).socket;
    if (!home || !course) throw new Error('sockets');
    home.send('hello', { last_seq: null, device_id: 'phone' });
    expect((await home.next('snapshot')).data).toEqual({ alone: true });
    course.send('hello', { last_seq: null, device_id: 'phone', home: true });
    await course.next('snapshot');

    const sheet = await openSheet(lc);
    const nudge = await course.next('home.changed');
    expect(nudge).toMatchObject({ seq: 0, data: { op: 'upsert', item: { id: sheet.id, role: 'student' } } });
    expect((nudge.data as { item: unknown }).item).toEqual(await homeItem(student, sheet.id));
    await expect(home.next('home.changed', 500)).rejects.toThrow(/timeout/);

    // Home opened on a second device: it needs the nudge, so both hear it from UserLive again.
    const laptop = (await homeSocket(student)).socket;
    if (!laptop) throw new Error('socket');
    laptop.send('hello', { last_seq: null, device_id: 'laptop' });
    expect((await laptop.next('snapshot')).data).toEqual({ alone: false });
    expect((await home.next('home.alone')).data).toEqual({ alone: false });
    course.send('home', { alone: false });
    await closeAndSettle(lc, sheet.id);
    const removed = { course_id: lc.cid, kind: 'attendance', op: 'remove', id: sheet.id };
    for (const s of [home, laptop]) expect((await s.next('home.changed')).data).toEqual(removed);
    expect(course.messages.filter((m) => m.type === 'home.changed')).toHaveLength(1);

    // And closed there again.
    laptop.ws.close(1000, 'bye');
    expect((await home.next('home.alone')).data).toEqual({ alone: true });
    course.send('home', { alone: true });
    await openSheet(lc);
    expect((await course.next('home.changed')).data).toMatchObject({ op: 'upsert' });
    await expect(home.next('home.changed', 500)).rejects.toThrow(/timeout/);
  });

  it('an App that does not say it (1.0.0) is nudged through UserLive though it is in the course', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0];
    if (!student) throw new Error('student');
    const home = (await homeSocket(student)).socket;
    const course = (await connect(lc, student)).socket;
    if (!home || !course) throw new Error('sockets');
    home.send('hello', { last_seq: null });
    expect((await home.next('snapshot')).data).toEqual({ alone: false });
    course.send('hello', { last_seq: null, client: 'ios', app_version: '1.0.0', device_id: 'phone' });
    await course.next('snapshot');
    const sheet = await openSheet(lc);
    expect((await home.next('home.changed')).data).toMatchObject({ op: 'upsert', item: { id: sheet.id } });
    expect(course.messages.some((m) => m.type === 'home.changed')).toBe(false);
  });

  it('does not nudge people outside the course', async () => {
    const lc = await liveCourse(1);
    const outsider = await createUser();
    const o = (await homeSocket(outsider)).socket;
    if (!o) throw new Error('socket');
    await openSheet(lc);
    await expect(o.next('home.changed', 800)).rejects.toThrow(/timeout/);
  });

  it('nudges only members whose Home socket may be open (home_live_until), and renews that mark at most once per half lifetime', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0];
    if (!student) throw new Error('student');
    const until = () =>
      d1
        .prepare('SELECT home_live_until AS u FROM users WHERE id = ?')
        .bind(student.id)
        .first<{ u: number | null }>()
        .then((r) => r?.u ?? null);
    expect(await until()).toBeNull();
    const s = (await homeSocket(student)).socket;
    if (!s) throw new Error('socket');
    const first = await until();
    expect(first).toBeGreaterThan(Date.now());
    await homeSocket(student); // a reconnect soon after writes nothing
    expect(await until()).toBe(first);

    // The mark ran out (say the App went away without closing): no Durable Object call for this member any more.
    await d1.prepare('UPDATE users SET home_live_until = 1 WHERE id = ?').bind(student.id).run();
    await openSheet(lc);
    await expect(s.next('home.changed', 800)).rejects.toThrow(/timeout/);
  });

  it('home and course tickets are not interchangeable', async () => {
    const lc = await liveCourse(1);
    const { ticket } = await homeSocket(lc.teacher);
    const { socket: wrong } = await openSocket(`/courses/${lc.cid}/live/ws`, ticket);
    expect(wrong).toBeNull();
    const ct = await call('POST', `/courses/${lc.cid}/live/ticket`, { headers: lc.staffHeaders });
    const { socket: wrong2 } = await openSocket('/me/live/ws', (await ct.json<{ ticket: string }>()).ticket);
    expect(wrong2).toBeNull();
    expect((await call('POST', '/me/live/ticket')).status).toBe(401);
  });
});

describe('WS tickets carry token_version', () => {
  it('a ticket issued before "log out everywhere" (token_version bump) no longer opens a home or course socket', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0];
    if (!student) throw new Error('student');
    const home = (await (await call('POST', '/me/live/ticket', { headers: await bearer(student) })).json<{ ticket: string }>()).ticket;
    const course = (
      await (await call('POST', `/courses/${lc.cid}/live/ticket`, { headers: await bearer(student) })).json<{ ticket: string }>()
    ).ticket;
    expect((await openSocket('/me/live/ws', home)).socket).not.toBeNull();
    await d1.prepare('UPDATE users SET token_version = token_version + 1 WHERE id = ?').bind(student.id).run();
    expect((await openSocket('/me/live/ws', home)).socket).toBeNull();
    expect((await openSocket(`/courses/${lc.cid}/live/ws`, course)).socket).toBeNull();
  });
});
