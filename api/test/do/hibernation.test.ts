/**
 * Hibernation: evicting a live Durable Object with sockets open must keep the sockets, their attachments
 * (identity, locale, rate window) and every push path working after the next wake. A socket whose attachment
 * is missing or malformed (serialized by older code) is closed and skipped; it never breaks a broadcast to
 * the rest of the class. UserLive heartbeats are the fixed raw `ping`/`pong` auto-response pair.
 */
import { env } from 'cloudflare:workers';
import { evictDurableObject, runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { userLiveName } from '../../src/durable-objects/live/UserLive';
import { POLICY } from '../../src/lib/policy';
import { rawLiveStub } from '../../src/services/live/liveClient';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';
import { connect, liveCourse, openSheet, type LiveCourse, type TestSocket } from '../helpers/live';

type AnyStub = Parameters<typeof evictDurableObject>[0];
type RawAttachment = Record<string, unknown>;

/**
 * Evict with sockets hibernated. Deliberately no catch: evictDurableObject rejects when the object is not
 * running, and every caller below first connects or pushes, so a rejection here is a real failure (the test
 * would otherwise pass without ever hibernating), never something to swallow.
 */
async function evictHibernated(stub: AnyStub): Promise<void> {
  await evictDurableObject(stub, { webSockets: 'hibernate' });
}

function mustSocket(socket: TestSocket | null): TestSocket {
  if (socket === null) throw new Error('no socket');
  return socket;
}

async function open(lc: { cid: string }, user: { id: string }, deviceId?: string): Promise<TestSocket> {
  const socket = mustSocket((await connect(lc, user)).socket);
  socket.send('hello', deviceId === undefined ? {} : { device_id: deviceId });
  await socket.next('snapshot');
  return socket;
}

/** The raw attachments as the runtime kept them, by user id: what hibernation has to hand back unchanged. */
async function attachments(stub: LiveCourse['stub']): Promise<RawAttachment[]> {
  const atts = await runInDurableObject(stub, (_instance, state) =>
    state.getWebSockets().map((ws) => ws.deserializeAttachment() as RawAttachment | null),
  );
  return atts.filter((att): att is RawAttachment => att !== null).sort((a, b) => String(a.uid).localeCompare(String(b.uid)));
}

/** Replace one user's socket attachment with `value`, as older code (or no code) may have left it. */
async function replaceAttachment(stub: LiveCourse['stub'], uid: string, value: unknown): Promise<void> {
  await runInDurableObject(stub, (_instance, state) => {
    const ws = state.getWebSockets().find((s) => (s.deserializeAttachment() as RawAttachment | null)?.uid === uid);
    if (ws === undefined) throw new Error(`no socket for ${uid}`);
    ws.serializeAttachment(value);
  });
}

async function onlineIds(stub: LiveCourse['stub']): Promise<string[]> {
  const res = await stub.onlineUsers();
  return [...res.value].sort();
}

/** One content broadcast naming the bad socket's user first, then the good one's: order must not matter. */
async function broadcastToUsers(lc: LiveCourse, firstUid: string, secondUid: string) {
  return lc.stub.contentEvent({
    courseId: lc.cid,
    type: 'announcement.changed',
    targets: [
      { to: `user:${firstUid}`, data: { course_id: lc.cid, op: 'create', title: 'First target' } },
      { to: `user:${secondUid}`, data: { course_id: lc.cid, op: 'create', title: 'Second target' } },
    ],
  });
}

describe('CourseLive hibernation', () => {
  it('restores identity, locale, device, view and expiry; presence, push and kick work after the wake', async () => {
    const teacher = await createUser({ role: 'teacher', locale: 'en' });
    const cid = await createCourse(teacher);
    const student = await createUser();
    await addMember(cid, student, 'student', 1);
    const lc: LiveCourse = { cid, teacher, students: [student], staffHeaders: await bearer(teacher), stub: rawLiveStub(env, cid) };

    const staff = await open(lc, teacher, 'teacher-ipad');
    staff.send('view', { mode: 'projector' });
    // A second hello is the barrier that the view change was stored before the eviction.
    staff.send('hello', { device_id: 'teacher-ipad' });
    await staff.next('snapshot');
    const pupil = await open(lc, student, 'student-phone');

    const before = await attachments(lc.stub);
    expect(before).toHaveLength(2);
    expect(before.find((att) => att.uid === teacher.id)).toMatchObject({
      staff: true,
      locale: 'en',
      device: 'teacher-ipad',
      view: 'projector',
    });
    expect(before.find((att) => att.uid === student.id)).toMatchObject({ staff: false, locale: 'zh-TW', device: 'student-phone' });
    expect(await onlineIds(lc.stub)).toEqual([student.id, teacher.id].sort());

    await evictHibernated(lc.stub);

    // The first call after the eviction wakes a fresh instance; presence comes from the restored attachments.
    expect(await onlineIds(lc.stub)).toEqual([student.id, teacher.id].sort());
    expect(await attachments(lc.stub)).toEqual(before);

    const sheet = await openSheet(lc);
    expect((await pupil.next('attendance.opened')).data).toMatchObject({ attendance_id: sheet.id, mode: 'quick' });
    expect((await staff.next('attendance.opened')).data).toMatchObject({ attendance_id: sheet.id });

    expect(await lc.stub.kick({ userId: student.id, code: 4003 })).toEqual({ ok: true, value: 1 });
    expect((await pupil.closed).code).toBe(4003);
    expect(await onlineIds(lc.stub)).toEqual([teacher.id]);
    staff.send('hello', { device_id: 'teacher-ipad' });
    expect((await staff.next('snapshot')).type).toBe('snapshot');
  });

  it('keeps the per-socket rate window across an eviction instead of resetting the budget', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0] ?? lc.teacher;
    const socket = await open(lc, student);
    const { limit } = POLICY.WS_MSG_LIMIT;
    // hello (1) + views + hello (the barrier) leaves the window one message short of the limit.
    for (let i = 0; i < limit - 3; i++) socket.send('view', { mode: 'student' });
    socket.send('hello', {});
    await socket.next('snapshot');
    const [att] = await attachments(lc.stub);
    expect(att?.rate).toMatchObject({ count: limit - 1 });

    await evictHibernated(lc.stub);

    socket.send('view', { mode: 'student' }); // the limit-th message: still allowed
    socket.send('view', { mode: 'student' }); // one past it: the restored window closes the socket
    const closed = await Promise.race([
      socket.closed,
      new Promise<never>((_resolve, reject) =>
        setTimeout(() => {
          reject(new Error('socket stayed open past the rate limit'));
        }, 2000),
      ),
    ]);
    expect(closed.code).toBe(4008);
  });
});

describe('CourseLive bad attachments', () => {
  it.each<[string, (uid: string) => unknown]>([
    ['no attachment at all', () => null],
    ['an empty attachment', () => ({})],
    ['identity without role or expiry', (uid) => ({ uid })],
  ])('a socket with %s is closed and skipped, and the rest of the broadcast still lands', async (_label, make) => {
    const lc = await liveCourse(2);
    const [bad, good] = lc.students;
    if (!bad || !good) throw new Error('students');
    const staff = await open(lc, lc.teacher);
    const badSocket = await open(lc, bad);
    const goodSocket = await open(lc, good);
    await replaceAttachment(lc.stub, bad.id, make(bad.id));

    expect(await broadcastToUsers(lc, bad.id, good.id)).toEqual({ ok: true, value: null });
    expect((await goodSocket.next('announcement.changed')).data).toMatchObject({ title: 'Second target' });
    expect((await badSocket.closed).code).toBe(4001); // closed as expired: the client redials with a current attachment
    expect(badSocket.messages.filter((m) => m.type === 'announcement.changed')).toHaveLength(0);

    // Presence and kick read the same attachments and must not trip over the bad socket either.
    expect(await onlineIds(lc.stub)).toEqual([good.id, lc.teacher.id].sort());
    expect(await lc.stub.kick({ userId: good.id, code: 4003 })).toEqual({ ok: true, value: 1 });
    expect((await goodSocket.closed).code).toBe(4003);
    staff.send('hello', {});
    expect((await staff.next('snapshot')).type).toBe('snapshot');
  });

  it('a socket serialized before locale existed defaults to zh-TW and keeps working', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0] ?? lc.teacher;
    const socket = await open(lc, student);
    const [att] = await attachments(lc.stub);
    if (!att) throw new Error('attachment');
    const legacy = { ...att };
    delete legacy.locale;
    await replaceAttachment(lc.stub, student.id, legacy);

    socket.send('hello', {});
    expect((await socket.next('snapshot')).type).toBe('snapshot');
    // The hello re-serializes the parsed attachment, so the defaulted locale is now stored on the socket.
    const [restored] = await attachments(lc.stub);
    expect(restored).toMatchObject({ uid: student.id, locale: 'zh-TW' });
    expect(await onlineIds(lc.stub)).toEqual([student.id]);
  });

  it('fields that can be defaulted (name, device, view, rate window, connect time) do not close the socket', async () => {
    const lc = await liveCourse(2);
    const [legacyUser, good] = lc.students;
    if (!legacyUser || !good) throw new Error('students');
    const legacySocket = await open(lc, legacyUser);
    const goodSocket = await open(lc, good);
    const atts = await attachments(lc.stub);
    const expiresAt = atts.find((att) => att.uid === legacyUser.id)?.expiresAt;
    await replaceAttachment(lc.stub, legacyUser.id, { uid: legacyUser.id, staff: false, expiresAt });

    expect(await broadcastToUsers(lc, legacyUser.id, good.id)).toEqual({ ok: true, value: null });
    expect((await legacySocket.next('announcement.changed')).data).toMatchObject({ title: 'First target' });
    expect((await goodSocket.next('announcement.changed')).data).toMatchObject({ title: 'Second target' });
    legacySocket.send('hello', {});
    expect((await legacySocket.next('snapshot')).type).toBe('snapshot');
    expect(await onlineIds(lc.stub)).toEqual([good.id, legacyUser.id].sort());
  });
});

interface RawSocket {
  ws: WebSocket;
  raw: string[];
  closed: Promise<{ code: number }>;
  /** The next raw frame matching `pred` that no earlier wait consumed. */
  nextRaw: (label: string, pred: (frame: string) => boolean) => Promise<string>;
  nextFrame: (type: string) => Promise<{ type: string; data: Record<string, unknown> }>;
}

/** A UserLive socket through the same forwarded upgrade the Worker makes; frames stay raw so `pong` is visible. */
async function connectUserLive(uid: string) {
  const ns = env.UNICOU_USER_LIVE;
  const stub = ns.get(ns.idFromName(userLiveName(uid)));
  const res = await stub.fetch('https://user-live/ws', { headers: { Upgrade: 'websocket', 'X-UniCou-User': uid } });
  expect(res.status).toBe(101);
  const ws = res.webSocket;
  if (ws === null) throw new Error('no socket');
  ws.accept();
  const raw: string[] = [];
  const taken = new Set<number>();
  const waiters: { pred: (frame: string) => boolean; resolve: (frame: string) => void }[] = [];
  let resolveClose!: (v: { code: number }) => void;
  const closed = new Promise<{ code: number }>((resolve) => (resolveClose = resolve));
  ws.addEventListener('message', (event) => {
    const frame = event.data as string;
    raw.push(frame);
    const index = raw.length - 1;
    for (const waiter of waiters.splice(0)) {
      if (!taken.has(index) && waiter.pred(frame)) {
        taken.add(index);
        waiter.resolve(frame);
      } else waiters.push(waiter);
    }
  });
  ws.addEventListener('close', (event) => {
    resolveClose({ code: event.code });
  });
  const socket: RawSocket = {
    ws,
    raw,
    closed,
    nextRaw: (label, pred) => {
      const index = raw.findIndex((frame, i) => !taken.has(i) && pred(frame));
      if (index >= 0) {
        taken.add(index);
        return Promise.resolve(raw[index] as string);
      }
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => {
          reject(new Error(`timeout waiting for ${label}; got ${raw.join(' | ')}`));
        }, 2000);
        waiters.push({
          pred,
          resolve: (frame) => {
            clearTimeout(timer);
            resolve(frame);
          },
        });
      });
    },
    nextFrame: async (type) =>
      JSON.parse(
        await socket.nextRaw(type, (frame) => {
          try {
            return (JSON.parse(frame) as { type?: unknown }).type === type;
          } catch {
            return false;
          }
        }),
      ) as { type: string; data: Record<string, unknown> },
  };
  return { stub, socket };
}

async function helloUserLive(socket: RawSocket): Promise<void> {
  socket.ws.send(JSON.stringify({ type: 'hello', data: {} }));
  expect((await socket.nextFrame('snapshot')).data).toEqual({ alone: false }); // it did not say which copy it is
}

/** Await a close with a bound, so a socket that is never closed fails in seconds with its frames, not at the test timeout. */
async function expectClosed(socket: RawSocket, code: number): Promise<void> {
  const closed = await Promise.race([
    socket.closed,
    new Promise<never>((_resolve, reject) => {
      setTimeout(() => {
        reject(new Error(`timeout waiting for close ${code}; got ${socket.raw.join(' | ')}`));
      }, 2000);
    }),
  ]);
  expect(closed.code).toBe(code);
}

describe('UserLive hibernation', () => {
  it('pushes home and notification frames to the hibernated socket after the wake', async () => {
    const user = await createUser();
    const { stub, socket } = await connectUserLive(user.id);
    await helloUserLive(socket);

    await evictHibernated(stub);

    await stub.notify([{ course_id: 'course-1', kind: 'attendance' }]);
    expect((await socket.nextFrame('home.changed')).data).toMatchObject({ course_id: 'course-1', kind: 'attendance' });
    await stub.notifyNotification({
      id: 'notification-1',
      kind: 'announcement',
      course_id: 'course-1',
      course_name: 'Course',
      course_color: null,
      ref_id: null,
      title: 'Moved',
      body: null,
      created_at: 1,
      read_at: null,
      link: '/courses/course-1',
    });
    expect((await socket.nextFrame('notification.created')).data).toMatchObject({ item: { id: 'notification-1' } });
    await stub.notifyNotificationRead(null);
    expect((await socket.nextFrame('notification.read')).data).toEqual({ id: null, all: true });
  });

  it('answers a raw ping with the fixed pong after an eviction', async () => {
    const user = await createUser();
    const { stub, socket } = await connectUserLive(user.id);
    await helloUserLive(socket);
    await evictHibernated(stub);
    socket.ws.send('ping');
    // Miniflare cannot show whether the runtime answered without waking the object or woke it and the
    // auto-response still replied, so this asserts the wire behavior only: the exact fixed `pong` frame,
    // with no JSON envelope and no timestamp. The no-wake property rests on setWebSocketAutoResponse.
    expect(await socket.nextRaw('pong', (frame) => frame === 'pong')).toBe('pong');
  });

  it.each<[string, (uid: string) => unknown]>([
    ['no attachment at all', () => null],
    ['identity without expiry', (uid) => ({ uid })],
  ])('a socket with %s is closed on the next connect and the new socket still gets pushes', async (_label, make) => {
    const user = await createUser();
    const first = await connectUserLive(user.id);
    await helloUserLive(first.socket);
    // Mark the first socket's server side while it is the only one: getWebSockets() order is not
    // guaranteed, so after the second connect an index could name either client.
    await runInDurableObject(first.stub, (_instance, state) => {
      const ws = state.getWebSockets()[0];
      if (ws === undefined) throw new Error('no server socket');
      const att = ws.deserializeAttachment() as RawAttachment;
      ws.serializeAttachment({ ...att, marker: 'first' });
    });
    const second = await connectUserLive(user.id);
    await helloUserLive(second.socket);
    await runInDurableObject(first.stub, (_instance, state) => {
      const ws = state.getWebSockets().find((s) => (s.deserializeAttachment() as RawAttachment | null)?.marker === 'first');
      if (ws === undefined) throw new Error('no marked server socket');
      ws.serializeAttachment(make(user.id));
    });

    // Making room for a new socket reads every attachment to find the oldest: the bad one is closed and
    // skipped, never thrown, and the sockets that stay open keep receiving pushes.
    const third = await connectUserLive(user.id);
    await expectClosed(first.socket, 4001); // closed as expired: the client redials with a current attachment
    await helloUserLive(third.socket);
    await third.stub.notify([{ course_id: 'course-2', kind: 'activity' }]);
    expect((await second.socket.nextFrame('home.changed')).data).toMatchObject({ course_id: 'course-2', kind: 'activity' });
    expect((await third.socket.nextFrame('home.changed')).data).toMatchObject({ course_id: 'course-2', kind: 'activity' });
  });

  it('a socket without a connect time is defaulted, not closed, and still gets pushes', async () => {
    const user = await createUser();
    const { stub, socket } = await connectUserLive(user.id);
    await helloUserLive(socket);
    await runInDurableObject(stub, (_instance, state) => {
      const ws = state.getWebSockets()[0];
      if (ws === undefined) throw new Error('no server socket');
      const att = ws.deserializeAttachment() as RawAttachment;
      delete att.connectedAt;
      ws.serializeAttachment(att);
    });
    await stub.notify([{ course_id: 'course-3', kind: 'attendance' }]);
    expect((await socket.nextFrame('home.changed')).data).toMatchObject({ course_id: 'course-3' });
  });
});
