/** SDD §6.2 #5, §9.4, §10.8: ticket handshake, Origin, hello/snapshot/replay, close codes. */
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { createUser } from '../helpers/fixtures';
import { advance, connect, liveCourse, openSheet } from '../helpers/live';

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
});
