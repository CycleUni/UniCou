/** SDD §6.2 #5, §9.4, §10.8: ticket handshake, Origin, hello/snapshot/replay, close codes. */
import { evictDurableObject, runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { createUser } from '../helpers/fixtures';
import {
  advance,
  connect,
  connectGuest,
  createQuestion,
  liveCourse,
  openSheet,
  playQuestion,
  type LiveCourse,
  type TestSocket,
} from '../helpers/live';

describe('WebSocket handshake', () => {
  it('upgrades with a valid ticket and selects unicou.v1', async () => {
    const lc = await liveCourse(1);
    const { res, socket } = await connect(lc, lc.teacher);
    expect(res.status).toBe(101);
    expect(res.headers.get('Sec-WebSocket-Protocol')).toBe('unicou.v1');
    socket?.send('hello', {});
    const snap = await socket?.next('snapshot');
    expect(snap?.data).toHaveProperty('server_now');
  });

  it('rejects missing/garbage tickets, a ticket for another course, and non-members', async () => {
    const lc = await liveCourse(1);
    const other = await liveCourse(0);
    expect((await connect(lc, lc.teacher, { protocols: 'unicou.v1' })).res.status).toBe(401);
    expect((await connect(lc, lc.teacher, { protocols: 'unicou.v1, ticket.garbage' })).res.status).toBe(401);
    // a ticket minted for `other` used against `lc`
    const t = await (await call('POST', `/courses/${other.cid}/live/ticket`, { headers: other.staffHeaders })).json<{ ticket: string }>();
    expect((await connect(lc, lc.teacher, { protocols: `unicou.v1, ticket.${t.ticket}` })).res.status).toBe(401);
    const outsider = await createUser();
    expect((await call('POST', `/courses/${lc.cid}/live/ticket`, { headers: { Authorization: 'Bearer x' } })).status).toBe(401);
    expect((await connect(lc, outsider)).res.status).not.toBe(101);
  });

  it('checks the browser Origin with the CORS allowlist; native clients without Origin pass', async () => {
    const lc = await liveCourse(1);
    expect((await connect(lc, lc.teacher, { origin: 'https://evil.example' })).res.status).toBe(403);
    expect((await connect(lc, lc.teacher, { origin: null })).res.status).toBe(101);
  });
});

describe('events, replay and close codes', () => {
  it('students get attendance.opened; staff get counts; replay by last_seq', async () => {
    const lc = await liveCourse(1);
    const staff = (await connect(lc, lc.teacher)).socket;
    const student = (await connect(lc, lc.students[0] ?? lc.teacher)).socket;
    staff?.send('hello', {});
    student?.send('hello', {});
    await staff?.next('snapshot');
    await student?.next('snapshot');
    const s = await openSheet(lc);
    const opened = await student?.next('attendance.opened');
    expect(opened?.data).toMatchObject({ attendance_id: s.id, mode: 'quick' });

    // replay: a fresh connection with last_seq one before the opened event gets it again
    const late = (await connect(lc, lc.students[0] ?? lc.teacher)).socket;
    late?.send('hello', { last_seq: (opened?.seq ?? 1) - 1 });
    expect((await late?.next('attendance.opened'))?.seq).toBe(opened?.seq);
  });

  it('a second connection from the same device replaces the first (4009)', async () => {
    const lc = await liveCourse(1);
    const a = (await connect(lc, lc.teacher)).socket;
    a?.send('hello', { device_id: 'ipad-1' });
    await a?.next('snapshot');
    const b = (await connect(lc, lc.teacher)).socket;
    b?.send('hello', { device_id: 'ipad-1' });
    expect((await a?.closed)?.code).toBe(4009);
  });

  it('one person holds at most LIVE_CONN_PER_USER sockets on a course: a new one past the cap replaces the oldest (4009)', async () => {
    const lc = await liveCourse(1);
    const sockets = [];
    for (let i = 0; i < POLICY.LIVE_CONN_PER_USER; i++) {
      const s = (await connect(lc, lc.teacher)).socket;
      s?.send('hello', {});
      await s?.next('snapshot');
      if (!s) throw new Error('socket');
      sockets.push(s);
    }
    const extra = (await connect(lc, lc.teacher)).socket;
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
    // Someone else's sockets on the same course are not counted against the teacher's.
    const other = (await connect(lc, lc.students[0] ?? lc.teacher)).socket;
    other?.send('hello', {});
    expect((await other?.next('snapshot'))?.type).toBe('snapshot');
  });

  it('closes with 4008 when a connection sends more than 20 messages in 10 s', async () => {
    const lc = await liveCourse(1);
    const s = (await connect(lc, lc.teacher)).socket;
    for (let i = 0; i <= POLICY.WS_MSG_LIMIT.limit; i++) s?.send('view', { mode: 'console' });
    expect((await s?.closed)?.code).toBe(4008);
  });

  it('closes with 4001 once the connection outlives LIVE_CONN_MAX_AGE', async () => {
    const lc = await liveCourse(1);
    const s = (await connect(lc, lc.teacher)).socket;
    advance(POLICY.LIVE_CONN_MAX_AGE + 1);
    s?.send('hello', {});
    expect((await s?.closed)?.code).toBe(4001);
  });

  it('kick() closes all of a user’s sockets with the given code', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const s = (await connect(lc, st)).socket;
    s?.send('hello', {});
    await s?.next('snapshot');
    await lc.stub.kick({ userId: st.id, code: 4003 });
    expect((await s?.closed)?.code).toBe(4003);
  });

  it('answers garbage with an error frame instead of crashing', async () => {
    const lc = await liveCourse(1);
    const s = (await connect(lc, lc.teacher)).socket;
    s?.ws.send('{not json');
    expect((await s?.next('error'))?.data).toEqual({ code: 'live.errBadMessage' });
  });

  it('refuses a message over 2048 without reading it, text or bytes', async () => {
    const lc = await liveCourse(1);
    const s = (await connect(lc, lc.teacher)).socket;
    // A hello that would be answered if it were read.
    const hello = (pad: number) => JSON.stringify({ type: 'hello', data: { pad: 'x'.repeat(pad) } });
    const fits = 2048 - hello(0).length;
    s?.ws.send(hello(fits));
    await s?.next('snapshot');
    s?.ws.send(hello(fits + 1));
    expect((await s?.next('error'))?.data).toEqual({ code: 'live.errBadMessage' });
    s?.ws.send(new TextEncoder().encode(hello(fits + 1)));
    expect((await s?.next('error'))?.data).toEqual({ code: 'live.errBadMessage' });
    expect(s?.messages.filter((m) => m.type === 'snapshot')).toHaveLength(1);
  });
});

describe('stored events wait for the hello', () => {
  const must = (s: TestSocket | null): TestSocket => {
    if (s === null) throw new Error('socket');
    return s;
  };
  const stored = (s: TestSocket) => s.messages.filter((m) => m.type !== 'snapshot' && m.seq > 0);

  /** A socket that said hello, and the seq its snapshot ended at (what a client that then dropped holds as last_seq). */
  async function ready(lc: LiveCourse, user: { id: string }) {
    const socket = must((await connect(lc, user)).socket);
    socket.send('hello', {});
    const snap = await socket.next('snapshot');
    return { socket, seq: snap.seq };
  }

  /** A frame without a seq to everyone: it goes out as ever, so whatever was pushed before it has arrived with it. */
  async function barrier(lc: LiveCourse, sockets: TestSocket[]) {
    const data = { course_id: lc.cid, op: 'create', title: 'Barrier' };
    await lc.stub.contentEvent({
      courseId: lc.cid,
      type: 'announcement.changed',
      targets: [
        { to: 'staff', data },
        { to: 'students', data },
      ],
    });
    for (const s of sockets) await s.next('announcement.changed');
  }

  it('what is pushed between the connect and the hello arrives with the replay, in order and once', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0] ?? lc.teacher;
    const { seq } = await ready(lc, lc.teacher);
    const staff = must((await connect(lc, lc.teacher)).socket);
    const pupil = must((await connect(lc, student)).socket);

    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await openSheet(lc);
    await barrier(lc, [staff, pupil]);
    expect(stored(staff)).toEqual([]);
    expect(stored(pupil)).toEqual([]);

    for (const s of [staff, pupil]) {
      s.send('hello', { last_seq: seq });
      await s.next('attendance.opened');
      await barrier(lc, [s]);
      const got = stored(s);
      expect(got.map((m) => m.type).filter((t) => t.endsWith('.opened'))).toEqual(['activity.opened', 'attendance.opened']);
      const seqs = got.map((m) => m.seq);
      expect(seqs).toEqual([...new Set(seqs)].sort((a, b) => a - b));
    }
    // From here on it is a socket like any other.
    const close = await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    expect(close.status).toBe(200);
    await staff.next('activity.closed');
    await pupil.next('activity.closed');
  });

  it('marks the replayed events, which keep the time they happened at, and nothing else', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0] ?? lc.teacher;
    const { socket: teacher, seq } = await ready(lc, lc.teacher);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    const live = await teacher.next('activity.opened');
    expect(live).not.toHaveProperty('replay');
    const on = await call('PATCH', `/activities/${q.id}/public`, { body: { enabled: true }, headers: lc.staffHeaders });
    const { public_code: code } = await on.json<{ public_code: string }>();
    const { guest_token } = await (await call('POST', '/public/join', { body: { code } })).json<{ guest_token: string }>();
    advance(5_000);

    const staff = must((await connect(lc, lc.teacher)).socket);
    const pupil = must((await connect(lc, student)).socket);
    const guest = must((await connectGuest(q.id, guest_token)).socket);
    for (const s of [staff, pupil, guest]) {
      s.send('hello', { last_seq: seq });
      expect(await s.next('activity.opened')).toMatchObject({ seq: live.seq, ts: live.ts, replay: true });
    }
    await barrier(lc, [staff, pupil]);
    await openSheet(lc);
    for (const s of [staff, pupil]) {
      expect((await s.next('attendance.opened')).ts).toBeGreaterThan(live.ts);
      for (const m of s.messages.filter((f) => f.seq === 0 || f.type === 'attendance.opened')) expect(m).not.toHaveProperty('replay');
    }
    const { socket: fresh } = await ready(lc, student);
    expect(fresh.messages[0]).not.toHaveProperty('replay');
  });

  it('a hello without last_seq gets a snapshot that holds what was pushed before it, and the next event after it', async () => {
    const lc = await liveCourse(1);
    const pupil = must((await connect(lc, lc.students[0] ?? lc.teacher)).socket);
    const first = await openSheet(lc);
    await barrier(lc, [pupil]);
    expect(stored(pupil)).toEqual([]);
    pupil.send('hello', {});
    const snap = await pupil.next('snapshot');
    expect(JSON.stringify(snap.data)).toContain(first.id);
    await call('POST', `/attendance/${first.id}/close`, { headers: lc.staffHeaders });
    expect((await pupil.next('attendance.closed')).seq).toBeGreaterThan(snap.seq);
  });

  it('a guest waits for its hello too', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    const on = await call('PATCH', `/activities/${q.id}/public`, { body: { enabled: true }, headers: lc.staffHeaders });
    const { public_code: code } = await on.json<{ public_code: string }>();
    const { guest_token } = await (await call('POST', '/public/join', { body: { code } })).json<{ guest_token: string }>();
    const guest = must((await connectGuest(q.id, guest_token)).socket);
    const { socket: staff } = await ready(lc, lc.teacher);
    const live = await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    expect(live.status).toBe(200);
    await staff.next('activity.updated');
    guest.send('hello', {});
    await guest.next('snapshot');
    expect(guest.messages[0]?.type).toBe('snapshot');
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await guest.next('activity.closed');
  });

  it('waits across an eviction, and is an ordinary socket after the hello', async () => {
    const lc = await liveCourse(1);
    const { seq } = await ready(lc, lc.teacher);
    const pupil = must((await connect(lc, lc.students[0] ?? lc.teacher)).socket);
    await evictDurableObject(lc.stub, { webSockets: 'hibernate' });
    const first = await openSheet(lc);
    await barrier(lc, [pupil]);
    expect(stored(pupil)).toEqual([]);

    await evictDurableObject(lc.stub, { webSockets: 'hibernate' });
    pupil.send('hello', { last_seq: seq });
    expect((await pupil.next('attendance.opened')).data).toMatchObject({ attendance_id: first.id });
    expect(stored(pupil)).toHaveLength(1);
    await call('POST', `/attendance/${first.id}/close`, { headers: lc.staffHeaders });
    await pupil.next('attendance.closed');

    // Ready stays ready once the object has slept again.
    await evictDurableObject(lc.stub, { webSockets: 'hibernate' });
    await playQuestion(lc, await createQuestion(lc));
    await pupil.next('activity.opened');
  });

  it('a view sent right after the hello is kept', async () => {
    const lc = await liveCourse(1);
    const staff = must((await connect(lc, lc.teacher)).socket);
    staff.send('hello', {});
    staff.send('view', { mode: 'projector' });
    await staff.next('snapshot');
    staff.send('hello', {});
    await staff.next('snapshot');
    const views = await runInDurableObject(lc.stub, (_i, state) =>
      state.getWebSockets().map((ws) => (ws.deserializeAttachment() as { view: string }).view),
    );
    expect(views).toEqual(['projector']);
  });

  it('a course archived before the hello still says so before the close', async () => {
    const lc = await liveCourse(1);
    const pupil = must((await connect(lc, lc.students[0] ?? lc.teacher)).socket);
    await lc.stub.teardown({ courseId: lc.cid, reason: 'course_archived' });
    expect((await pupil.closed).code).toBe(4010);
    expect(pupil.messages.map((m) => [m.type, m.seq])).toEqual([['course.archived', 0]]);
  });

  it('a hello that cannot be answered closes the socket with a code the client redials on', async () => {
    const lc = await liveCourse(1);
    const pupil = must((await connect(lc, lc.students[0] ?? lc.teacher)).socket);
    await runInDurableObject(lc.stub, (instance) => {
      (instance as unknown as { ensureSeb: () => Promise<void> }).ensureSeb = () => Promise.reject(new Error('database away'));
    });
    pupil.send('hello', {});
    expect((await pupil.closed).code).toBe(1011);
  });
});
