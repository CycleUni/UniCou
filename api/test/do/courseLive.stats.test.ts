/** What a class is told while it answers (the counts, "your answer is in"): it costs no stored row, and whoever comes back still learns it. */
import { evictDurableObject, runInDurableObject } from 'cloudflare:test';
import { describe, expect, it, vi } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import {
  answer,
  connect,
  createQuestion,
  drainAlarms,
  liveCourse,
  opt,
  playQuestion,
  type LiveCourse,
  type TestSocket,
} from '../helpers/live';

async function join(lc: LiveCourse, user: { id: string }, lastSeq: number | null = null): Promise<TestSocket> {
  const { socket } = await connect(lc, user);
  if (socket === null) throw new Error('no socket');
  socket.send('hello', { last_seq: lastSeq });
  if (lastSeq === null) await socket.next('snapshot');
  return socket;
}

const stored = (lc: LiveCourse) =>
  runInDurableObject(lc.stub, async (_i, { storage }) => ({
    seq: storage.sql.exec<{ s: number }>(`SELECT MAX(seq) AS s FROM events`).one().s,
    stats: storage.sql.exec(`SELECT 1 FROM events WHERE type = 'stats.update'`).toArray().length,
    alarm: await storage.getAlarm(),
  }));

describe('counts while people answer', () => {
  it('reach staff without a stored event or an alarm; the final ones are stored', async () => {
    const lc = await liveCourse(3);
    const staff = await join(lc, lc.teacher);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    const { alarm } = await stored(lc);
    for (const s of lc.students) await answer(s, q, { options: [opt(q, 'B')] });
    let push = await staff.next('stats.update');
    while (push.data.answered_count !== 3) push = await staff.next('stats.update');
    expect(push.seq).toBe(0);
    expect(await stored(lc)).toMatchObject({ stats: 0, alarm });

    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    const final = await staff.next('stats.update');
    expect(final.seq).toBeGreaterThan(0);
    expect(final.data).toMatchObject({ activity_id: q.id, answered_count: 3 });
    expect((await stored(lc)).stats).toBe(1);
  });

  it('are sent to a client that comes back: staff always, a student once the key reached them', async () => {
    const lc = await liveCourse(3);
    const [answered = lc.teacher, waiting = lc.teacher, other = lc.teacher] = lc.students;
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await answer(answered, q, { options: [opt(q, 'B')] });

    // Up to date by seq, and still behind: the counts have none.
    const { seq } = await stored(lc);
    const staff = await join(lc, lc.teacher, seq);
    expect((await staff.next('stats.update')).data).toMatchObject({ activity_id: q.id, answered_count: 1 });
    const early = await join(lc, answered, seq);

    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    await early.next('activity.updated');
    await early.next('stats.update');
    expect(early.messages.filter((m) => m.type === 'stats.update' && m.seq === 0)).toEqual([]);

    // The counts after a reveal were stored; those of the next answer are not.
    const { status } = await answer(other, q, { options: [opt(q, 'A')] });
    expect(status).toBe(200);
    const last = (await stored(lc)).seq;
    const late = await join(lc, answered, last);
    const mine = await late.next('stats.update');
    expect(mine).toMatchObject({ seq: 0, data: { answered_count: 2, audience: 'students' } });
    expect(JSON.stringify(mine.data)).not.toContain(answered.id);
    const locked = await join(lc, waiting, last);
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await locked.next('activity.closed');
    expect(locked.messages.some((m) => m.type === 'stats.update')).toBe(false);
  });

  it('are pushed by the next evaluate when a restart lost the timer, and are exact at the close', async () => {
    const lc = await liveCourse(3);
    const staff = await join(lc, lc.teacher);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    for (const s of lc.students) await answer(s, q, { options: [opt(q, 'A')] });
    await evictDurableObject(lc.stub, { webSockets: 'hibernate' });
    const before = staff.messages.filter((m) => m.type === 'stats.update').length;
    await lc.stub.settle({ courseId: lc.cid });
    await new Promise((r) => setTimeout(r, 50));
    const pushed = staff.messages.filter((m) => m.type === 'stats.update');
    expect(pushed).toHaveLength(before + 1);
    expect(pushed.at(-1)).toMatchObject({ seq: 0, data: { answered_count: 3 } });
    // Once is enough: nothing new has arrived.
    await lc.stub.settle({ courseId: lc.cid });
    await new Promise((r) => setTimeout(r, 50));
    expect(staff.messages.filter((m) => m.type === 'stats.update')).toHaveLength(before + 1);

    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await evictDurableObject(lc.stub, { webSockets: 'hibernate' });
    await drainAlarms(lc.stub);
    await staff.next('activity.settled');
    const final = staff.messages.filter((m) => m.type === 'stats.update').at(-1);
    expect(final?.seq).toBeGreaterThan(0);
    expect(final?.data).toMatchObject({ answered_count: 3, roster_count: 3 });
  });
});

describe('how many have answered, told to the class', () => {
  const counts = (s: TestSocket) => s.messages.filter((m) => m.type === 'stats.count');

  it('reaches every student as a bare number, without a stored event, and again whoever comes back', async () => {
    const lc = await liveCourse(3);
    const [first = lc.teacher, second = lc.teacher, watching = lc.teacher] = lc.students;
    const phone = await join(lc, watching);
    const staff = await join(lc, lc.teacher);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    expect((await phone.next('stats.count')).data).toEqual({ activity_id: q.id, run_no: 1, answered_count: 0, roster_count: 3 });
    const { seq } = await stored(lc);
    await answer(first, q, { options: [opt(q, 'B')] });
    await answer(second, q, { options: [opt(q, 'A')] });
    let told = await phone.next('stats.count');
    while (told.data.answered_count !== 2) told = await phone.next('stats.count');
    expect(told.seq).toBe(0);
    // Never which option, never who.
    expect(Object.keys(told.data).sort()).toEqual(['activity_id', 'answered_count', 'roster_count', 'run_no']);
    expect(phone.messages.some((m) => m.type === 'stats.update')).toBe(false);
    expect(counts(staff)).toEqual([]);
    expect(await stored(lc)).toMatchObject({ seq, stats: 0 });

    const back = await join(lc, watching, seq);
    expect((await back.next('stats.count')).data).toMatchObject({ answered_count: 2, roster_count: 3 });
    const { socket } = await connect(lc, watching);
    socket?.send('hello', { last_seq: null });
    const snap = await socket?.next('snapshot');
    expect((snap?.data as { activities: unknown[] }).activities[0]).toMatchObject({ answered_count: 2, roster_count: 3 });
  });
});

describe('a student’s own answers on another device', () => {
  const rows = (lc: LiveCourse) =>
    runInDurableObject(
      lc.stub,
      (_i, { storage }) => storage.sql.exec(`SELECT 1 FROM events WHERE type = 'answer.accepted'`).toArray().length,
    );
  const accepted = (s: TestSocket) => s.messages.filter((m) => m.type === 'answer.accepted');

  it('arrive at once without a stored row, and again when it comes back; nobody else is told', async () => {
    const lc = await liveCourse(2);
    const [me = lc.teacher, other = lc.teacher] = lc.students;
    const q = await createQuestion(lc, { allow_revise: true });
    await playQuestion(lc, q);
    const here = await join(lc, me);
    const { seq } = await stored(lc);
    await answer(me, q, { options: [opt(q, 'B')] });
    await answer(me, q, { options: [opt(q, 'A')] });
    const first = await here.next('answer.accepted');
    expect(first).toMatchObject({ seq: 0, data: { activity_id: q.id, item_id: q.items[0]?.id, rev: 1 } });
    expect(await rows(lc)).toBe(0);

    const back = await join(lc, me, seq);
    expect(await back.next('answer.accepted')).toMatchObject({ seq: 0, data: { activity_id: q.id, item_id: q.items[0]?.id, rev: 2 } });
    const [stranger, staff] = [await join(lc, other, seq), await join(lc, lc.teacher, seq)];
    await staff.next('stats.update');

    // Away while it closed: told of the answer that was in, then of the close (the App forgets a question that settled).
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    await stranger.next('activity.closed');
    const late = await join(lc, me, seq);
    await late.next('activity.closed');
    const told = late.messages.filter((m) => ['answer.accepted', 'activity.closed'].includes(m.type));
    expect(told.map((m) => [m.type, (m.data as { rev?: number }).rev])).toEqual([
      ['answer.accepted', 2],
      ['activity.closed', undefined],
    ]);
    expect([accepted(stranger), accepted(staff)]).toEqual([[], []]);
    // One that knew of the close already is told nothing again.
    const known = await join(lc, me, (await stored(lc)).seq);
    await new Promise((r) => setTimeout(r, 50));
    expect(accepted(known)).toEqual([]);
  });

  it('a vote the discussion made a first vote is not told as the second', async () => {
    const lc = await liveCourse(2);
    const [me = lc.teacher] = lc.students;
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    const { seq: before } = await stored(lc);
    await answer(me, q, { options: [opt(q, 'B')] });
    const started = await lc.stub.startDiscussion({ courseId: lc.cid, activityId: q.id, discussionSec: 30 });
    expect(started.ok).toBe(true);
    const back = await join(lc, me, (await stored(lc)).seq);
    await new Promise((r) => setTimeout(r, 50));
    expect(accepted(back)).toEqual([]);

    // Away since before the vote: told of it before the discussion, and not again when the question closes.
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    const late = await join(lc, me, before);
    await late.next('activity.closed');
    const seen = late.messages.filter((m) => ['answer.accepted', 'activity.updated', 'activity.closed'].includes(m.type));
    expect(seen.map((m) => m.type)).toEqual(['answer.accepted', 'activity.updated', 'activity.closed']);
  });
});

it('a class that comes back at once: every answer is read once for all of them, and a new answer is in the next', async () => {
  const lc = await liveCourse(8);
  const q = await createQuestion(lc);
  await playQuestion(lc, q);
  for (const s of lc.students.slice(1)) await answer(s, q, { options: [opt(q, 'B')] });
  const { seq } = await stored(lc);
  // Those answers queued a push, which reads them all too: on a busy machine it could run while the reads are counted.
  await vi.waitFor(
    () =>
      runInDurableObject(lc.stub, (i) => {
        const { statsQueued } = i as unknown as { statsQueued: Map<string, boolean> };
        expect(statsQueued.get(q.id)).toBe(false);
      }),
    { timeout: 10_000 },
  );
  let reads = 0;
  await runInDurableObject(lc.stub, (i) => {
    const { store } = i as unknown as { store: { answers: (...a: unknown[]) => unknown } };
    const real = store.answers.bind(store);
    store.answers = (...a) => {
      reads++;
      return real(...a);
    };
  });
  // A busy machine must not let the counts grow old between two of them.
  const policy = POLICY as { LIVE_STATS_THROTTLE_MS: number };
  const throttle = policy.LIVE_STATS_THROTTLE_MS;
  policy.LIVE_STATS_THROTTLE_MS = 30_000;
  try {
    for (let i = 0; i < 5; i++)
      expect((await (await join(lc, lc.teacher, seq)).next('stats.update')).data).toMatchObject({ answered_count: 7 });
    expect(reads).toBe(1);
    await answer(lc.students[0] ?? lc.teacher, q, { options: [opt(q, 'A')] });
    expect((await (await join(lc, lc.teacher, seq)).next('stats.update')).data).toMatchObject({ answered_count: 8 });
  } finally {
    policy.LIVE_STATS_THROTTLE_MS = throttle;
  }
});
