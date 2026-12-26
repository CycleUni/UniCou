/** Revealed while open (or from the start): each student sees the key only after answering, then cannot change it. */
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import {
  answer,
  connect,
  connectGuest,
  createQuestion,
  drainAlarms,
  failD1,
  healD1,
  hello,
  liveCourse,
  opt,
  playQuestion,
  unitPhase,
  type LiveCourse,
  type Question,
  type TestSocket,
} from '../helpers/live';

type Opt = { is_correct?: boolean };

describe('reveal while open', () => {
  it('hides the key until the student answers, then sends it to them alone and locks the answer', async () => {
    const lc = await liveCourse(2);
    const [s1, s2] = lc.students;
    if (!s1 || !s2) throw new Error('two students');
    const q = await createQuestion(lc, { allow_revise: true });
    const w1 = (await connect(lc, s1)).socket;
    const w2 = (await connect(lc, s2)).socket;
    for (const ws of [w1, w2]) await hello(ws);
    if (!w1 || !w2) throw new Error('sockets');
    await playQuestion(lc, q);
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });

    // Neither student got the key with the open / reveal events.
    for (const w of [w1, w2]) {
      await w.next('activity.updated');
      for (const m of w.messages.filter((x) => x.type === 'activity.opened' || x.type === 'activity.updated')) {
        const items = (m.data.items ?? []) as { options: Opt[] }[];
        expect(items.every((i) => i.options.every((o) => !('is_correct' in o)))).toBe(true);
      }
    }
    const read = async (u: { id: string }) =>
      (await (await call('GET', `/activities/${q.id}`, { headers: await bearer(u) })).json<{ items: { options: Opt[] }[] }>()).items[0]
        ?.options ?? [];
    expect((await read(s1)).every((o) => !('is_correct' in o))).toBe(true);

    expect((await answer(s1, q, { options: [opt(q, 'A')] })).status).toBe(200);
    // s1 now has the key (live and REST); s2 still does not.
    const keyed = (await w1.next('activity.updated')).data.items as { options: Opt[] }[];
    expect(keyed[0]?.options.some((o) => o.is_correct === true)).toBe(true);
    expect((await read(s1)).some((o) => o.is_correct === true)).toBe(true);
    expect((await read(s2)).every((o) => !('is_correct' in o))).toBe(true);
    expect((await call('GET', `/activities/${q.id}/stats`, { headers: await bearer(s1) })).status).toBe(200);
    expect((await call('GET', `/activities/${q.id}/stats`, { headers: await bearer(s2) })).status).toBe(403);

    // Revising after seeing the key is refused even with allow_revise.
    expect((await answer(s1, q, { options: [opt(q, 'B')] })).status).toBe(409);
    // s2 can still answer.
    expect((await answer(s2, q, { options: [opt(q, 'B')] })).status).toBe(200);
  });
});

/** Hand-ins still arrive in the grace after the end, and until the run is settled nothing says that none is left to take. */
describe('reveal while the activity settles', () => {
  const keyed = (items: unknown) => JSON.stringify(items ?? null).includes('"is_correct"');
  const live = (lc: LiveCourse, q: Question, body: Record<string, unknown>) =>
    call('PATCH', `/activities/${q.id}/live`, { body, headers: lc.staffHeaders });
  const close = async (lc: LiveCourse, q: Question) => {
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  };
  /** What the REST reads give this student: the key, the class's results, their own marks. */
  const rest = async (q: Question, u: { id: string }) => {
    const headers = await bearer(u);
    const activity = await (await call('GET', `/activities/${q.id}`, { headers })).json<{ items: unknown }>();
    const stats = (await call('GET', `/activities/${q.id}/stats`, { headers })).status;
    const mine = await (await call('GET', `/activities/${q.id}/my-response`, { headers })).json<{ results: unknown }>();
    return { key: keyed(activity.items), stats, marks: keyed(mine.results) };
  };
  const joined = async (lc: LiveCourse, u: { id: string }): Promise<TestSocket> => {
    const { socket } = await connect(lc, u);
    await hello(socket);
    if (socket === null) throw new Error('no socket');
    return socket;
  };
  const LOCKED = { key: false, stats: 403, marks: false };
  const OUT = { key: true, stats: 200, marks: true };

  async function played(n = 2) {
    const lc = await liveCourse(n);
    const [done = lc.teacher, waiting = lc.teacher, late = lc.teacher] = lc.students;
    const q = await createQuestion(lc);
    const w = { done: await joined(lc, done), waiting: await joined(lc, waiting) };
    await playQuestion(lc, q);
    expect((await answer(done, q, { options: [opt(q, 'B')] })).status).toBe(200);
    return { lc, q, w, done, waiting, late };
  }
  /** No frame gave them the key or the class's results. */
  const nothingYet = (w: TestSocket) => {
    expect(w.messages.filter((m) => keyed(m.data)).map((m) => m.type)).toEqual([]);
    expect(w.messages.filter((m) => m.type === 'stats.update')).toEqual([]);
  };
  /** The settlement brings both, without a read of their own. */
  const settledFor = async (w: TestSocket) => {
    const { data } = await w.next('activity.settled');
    expect(data).toMatchObject({ revealed: true, stats: { answered_count: expect.any(Number) as number } });
    expect(keyed(data.items)).toBe(true);
  };

  it('closed, then revealed at once: who has not answered gets the key with the settlement', async () => {
    const { lc, q, w, done, waiting, late } = await played(3);
    await close(lc, q);
    expect(await unitPhase(lc.stub, q.id)).toBe('closing');
    expect((await live(lc, q, { revealed: true })).status).toBe(200);

    expect(keyed((await w.done.next('activity.updated')).data.items)).toBe(true);
    expect((await w.waiting.next('activity.updated')).data).toMatchObject({ revealed: true });
    nothingYet(w.waiting);
    expect(await rest(q, done)).toEqual(OUT);
    expect(await rest(q, waiting)).toEqual(LOCKED);
    // Coming back, to a snapshot or to the events missed.
    for (const [data, answered] of [
      [{}, 'snapshot'],
      [{ last_seq: 0 }, 'activity.updated'],
    ] as const) {
      const again = (await connect(lc, waiting)).socket;
      again?.send('hello', data);
      await again?.next(answered);
      if (again) nothingYet(again);
      again?.ws.close();
    }

    // Still taken in the grace: the key comes with it.
    const l = await joined(lc, late);
    expect((await answer(late, q, { options: [opt(q, 'A')] })).status).toBe(200);
    expect(keyed((await l.next('activity.updated')).data.items)).toBe(true);
    expect(await rest(q, late)).toEqual(OUT);

    await drainAlarms(lc.stub);
    await settledFor(w.waiting);
    expect(await rest(q, waiting)).toMatchObject({ key: true, stats: 200 });
  });

  it('revealed, then closed: the same', async () => {
    const { lc, q, w, done, waiting } = await played();
    expect((await live(lc, q, { revealed: true })).status).toBe(200);
    await close(lc, q);
    await w.waiting.next('activity.closed');
    nothingYet(w.waiting);
    expect(await rest(q, done)).toEqual(OUT);
    expect(await rest(q, waiting)).toEqual(LOCKED);
    await drainAlarms(lc.stub);
    await settledFor(w.waiting);
    expect(await rest(q, waiting)).toMatchObject({ key: true, stats: 200 });
  });

  it('stays so while the answers cannot be written, however long', async () => {
    const { lc, q, w, done, waiting } = await played();
    await close(lc, q);
    failD1((op, sql) => op === 'batch' && /insert into "responses"/i.test(sql));
    await drainAlarms(lc.stub, { max: 3 });
    expect(await unitPhase(lc.stub, q.id)).toBe('flushing');
    expect((await live(lc, q, { revealed: true })).status).toBe(200);
    await w.waiting.next('activity.updated');
    expect(await rest(q, done)).toEqual(OUT);
    expect(await rest(q, waiting)).toEqual(LOCKED);

    await drainAlarms(lc.stub, { max: 30 });
    expect(await unitPhase(lc.stub, q.id)).toBe('flush_failed');
    expect(await rest(q, waiting)).toEqual(LOCKED);
    nothingYet(w.waiting);
    healD1();
    await drainAlarms(lc.stub);
    await settledFor(w.waiting);
    expect(await rest(q, waiting)).toMatchObject({ key: true, stats: 200 });
  });

  it('a guest who has not answered: the same', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    const on = await call('PATCH', `/activities/${q.id}/public`, { body: { enabled: true }, headers: lc.staffHeaders });
    const { public_code: code } = await on.json<{ public_code: string }>();
    const { guest_token: token } = await (await call('POST', '/public/join', { body: { code } })).json<{ guest_token: string }>();
    const view = async () =>
      (await call('GET', `/public/activities/${q.id}`, { headers: { 'X-Guest-Token': token } })).json<{
        activity: { items: unknown };
        stats: unknown;
      }>();
    const { socket } = await connectGuest(q.id, token);
    await hello(socket);
    await close(lc, q);
    expect((await live(lc, q, { revealed: true })).status).toBe(200);
    const during = await view();
    expect(keyed(during.activity.items)).toBe(false);
    expect(during.stats).toBeNull();
    await drainAlarms(lc.stub);
    await socket?.next('activity.settled');
    const after = await view();
    expect(keyed(after.activity.items)).toBe(true);
    expect(after.stats).not.toBeNull();
  });

  it('an exam: nobody before it settles, handed in or not', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await createQuestion(lc, { kind: 'exam' }, { points: 1 });
    const w1 = await joined(lc, s1);
    await playQuestion(lc, q);
    for (const s of [s1, s2]) await call('GET', `/activities/${q.id}`, { headers: await bearer(s) });
    const handIn = await call('POST', `/activities/${q.id}/submission`, {
      body: { answers: [{ item_id: q.items[0]?.id, answer: { options: [opt(q, 'B')] } }] },
      headers: { ...(await bearer(s1)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(handIn.status).toBe(200);
    await close(lc, q);
    expect(await unitPhase(lc.stub, q.id)).toBe('closing');
    expect((await live(lc, q, { revealed: true })).status).toBe(200);
    await w1.next('activity.updated');
    nothingYet(w1);
    for (const s of [s1, s2]) expect(await rest(q, s)).toEqual(LOCKED);
    // Staff see the key all along.
    const staff = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ items: unknown }>();
    expect(keyed(staff.items)).toBe(true);

    await drainAlarms(lc.stub);
    await w1.next('activity.settled');
    expect(await rest(q, s1)).toEqual(OUT);
    expect((await rest(q, s2)).stats).toBe(200);
  });
});
