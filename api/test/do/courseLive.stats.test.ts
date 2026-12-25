/** The counts while a class answers: pushed from memory, so they cost no row, and still right for whoever comes back or restarts. */
import { evictDurableObject, runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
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
