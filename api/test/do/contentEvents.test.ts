/** Content events over the course socket: announcements, discussions, direct messages (docs/05 live protocol). */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { connect, liveCourse, type LiveCourse } from '../helpers/live';

async function open(lc: LiveCourse, user: { id: string }) {
  const socket = (await connect(lc, user)).socket;
  if (socket === null) throw new Error('no socket');
  socket.send('hello', {});
  await socket.next('snapshot');
  return socket;
}

const idem = () => ({ 'Idempotency-Key': crypto.randomUUID() });
const types = (s: { messages: { type: string }[] }) => s.messages.map((m) => m.type);
const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));
type Data = Record<string, unknown>;

describe('content events', () => {
  it('an announcement carries its content to staff and students: no read mark, no URL, unstored, one DO call', async () => {
    const lc = await liveCourse(3);
    const staff = await open(lc, lc.teacher);
    const sockets = await Promise.all(lc.students.map((s) => open(lc, s)));
    const state = () =>
      runInDurableObject(lc.stub, (_o, st) => ({
        events: st.storage.sql.exec<{ c: number }>('SELECT COUNT(*) AS c FROM events').one().c,
        alarm: st.storage.getAlarm(),
      }));
    const before = await state();
    const ns = env.UNICOU_COURSE_LIVE;
    let gets = 0;
    const counted = {
      idFromName: (n: string) => ns.idFromName(n),
      get: (id: DurableObjectId) => {
        gets++;
        return ns.get(id);
      },
    } as unknown as typeof ns;
    const res = await call('POST', `/courses/${lc.cid}/announcements`, {
      body: { title: 'Midterm moved', body: 'new room B2' },
      headers: { ...lc.staffHeaders, ...idem() },
      env: testEnv({ UNICOU_COURSE_LIVE: counted }),
    });
    expect(res.status).toBe(201);
    expect(gets).toBe(1);
    for (const s of [staff, ...sockets]) {
      const m = await s.next('announcement.changed');
      const d = m.data as Data;
      expect(m.seq).toBe(0);
      expect(d).toMatchObject({ course_id: lc.cid, op: 'create', title: 'Midterm moved', rev: 0 });
      expect(d.item).toMatchObject({ title: 'Midterm moved', body: 'new room B2', attachments: [] });
      expect(d.item).not.toHaveProperty('is_read');
    }
    expect(await state()).toEqual(before); // no replay-buffer row, no new alarm
  });

  it('an update carries the new rev; a delete only the id; an item over the cap is a hint', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    const s = await open(lc, st);
    const made = await (
      await call('POST', `/courses/${lc.cid}/announcements`, {
        body: { title: 'A', body: 'x' },
        headers: { ...lc.staffHeaders, ...idem() },
      })
    ).json<{ id: string; rev: number }>();
    await s.next('announcement.changed');
    await call('PATCH', `/announcements/${made.id}`, {
      body: { rev: made.rev, body: 'y'.repeat(POLICY.LIVE_CONTENT_MAX_BYTES + 100) },
      headers: lc.staffHeaders,
    });
    const upd = (await s.next('announcement.changed')).data as Data;
    expect(upd).toMatchObject({ op: 'update', rev: made.rev + 1, id: made.id, title: 'A' });
    expect(upd.item).toBeUndefined(); // too big: the client reads it when it is on screen
    await call('DELETE', `/announcements/${made.id}`, { headers: lc.staffHeaders });
    const del = (await s.next('announcement.changed')).data as Data;
    expect(del).toMatchObject({ op: 'delete', id: made.id });
    expect(del.item).toBeUndefined();
  });

  it('a direct message reaches course staff and that student only', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('students');
    const staff = await open(lc, lc.teacher);
    const sa = await open(lc, a);
    const sb = await open(lc, b);
    await call('PUT', `/courses/${lc.cid}/messages/open`, { body: { open: true }, headers: lc.staffHeaders });
    await sa.next('message.open');
    await sb.next('message.open');
    const res = await call('POST', `/courses/${lc.cid}/messages/${a.id}`, {
      body: { body: 'private words' },
      headers: { ...(await bearer(a)), ...idem() },
    });
    expect(res.status).toBe(201);
    const m = (await staff.next('message.changed')).data as Data;
    expect(m).toMatchObject({ student_id: a.id, op: 'send', item: { body: 'private words', from_student: true } });
    expect(m.item).not.toHaveProperty('mine');
    expect(m.student).toMatchObject({ id: a.id });
    const own = (await sa.next('message.changed')).data as Data;
    expect(own.item).toMatchObject({ body: 'private words' });
    expect(own.student).toBeUndefined(); // student numbers are staff's
    await wait(100);
    expect(types(sb)).not.toContain('message.changed');
    // The teacher writes to b: a hears nothing.
    await call('POST', `/courses/${lc.cid}/messages/${b.id}`, { body: { body: 'for b' }, headers: { ...lc.staffHeaders, ...idem() } });
    await sb.next('message.changed');
    await wait(100);
    expect(sa.messages.filter((x) => x.type === 'message.changed')).toHaveLength(1);
  });

  it('topic and replies reach members; a burst of replies is one leading frame plus one merged trailing frame', async () => {
    const lc = await liveCourse(2);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    const staff = await open(lc, lc.teacher);
    const s = await open(lc, st);
    const topic = await (
      await call('POST', `/courses/${lc.cid}/discussions`, {
        body: { title: 'Week 3', body: '' },
        headers: { ...lc.staffHeaders, ...idem() },
      })
    ).json<{ id: string }>();
    const created = (await s.next('discussion.changed')).data as Data;
    expect(created).toMatchObject({ id: topic.id, op: 'topic_create', title: 'Week 3' });
    expect(created.item).toMatchObject({ id: topic.id, reply_count: 0 });
    for (let i = 0; i < 6; i++)
      await call('POST', `/discussions/${topic.id}/replies`, { body: { body: `r${i}` }, headers: { ...(await bearer(st)), ...idem() } });
    await wait(POLICY.LIVE_HINT_COALESCE_MS + 500);
    const frames = staff.messages.filter((m) => m.type === 'discussion.changed' && (m.data as Data).op === 'reply_add');
    expect(frames.length).toBeLessThanOrEqual(3);
    const bodies = frames.flatMap((m) => ((m.data as Data).replies as { body: string }[]).map((r) => r.body));
    expect(bodies).toEqual(['r0', 'r1', 'r2', 'r3', 'r4', 'r5']); // nothing lost, in order
    const first = ((frames[0]?.data as Data).replies as Data[])[0];
    expect(first).toHaveProperty('author');
    expect(first).not.toHaveProperty('mine');
    // The student number is staff's.
    const studentFrames = s.messages.filter((m) => m.type === 'discussion.changed' && (m.data as Data).op === 'reply_add');
    const sr = ((studentFrames[0]?.data as Data).replies as { author: Data }[])[0];
    expect(sr?.author).not.toHaveProperty('student_no');
  });

  it('events are not replayed to a socket that connects later', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0];
    if (!st) throw new Error('student');
    await call('POST', `/courses/${lc.cid}/announcements`, {
      body: { title: 'before', body: '' },
      headers: { ...lc.staffHeaders, ...idem() },
    });
    const late = await open(lc, st);
    await wait(100);
    expect(types(late)).not.toContain('announcement.changed');
  });
});
