/** SDD §22.51.1: a teacher's phone moves their own projector, and only theirs. */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createUser } from '../helpers/fixtures';
import { connect, liveCourse, type LiveCourse, type TestSocket } from '../helpers/live';

async function quick(lc: LiveCourse): Promise<string> {
  const res = await call('POST', `/courses/${lc.cid}/quick`, { body: { type: 'single' }, headers: lc.staffHeaders });
  expect(res.status).toBe(201);
  return (await res.json<{ id: string }>()).id;
}

const cursors = (s: TestSocket) => s.messages.filter((m) => m.type === 'projector.cursor');

describe('projector cursor', () => {
  it('starts empty, is saved, and reaches this account sockets only', async () => {
    const lc = await liveCourse(1);
    const ta = await createUser({ role: 'teacher' });
    await addMember(lc.cid, ta, 'ta');
    const aid = await quick(lc);

    const wall = (await connect(lc, lc.teacher)).socket as TestSocket;
    const other = (await connect(lc, ta)).socket as TestSocket;
    const student = (await connect(lc, lc.students[0] as { id: string })).socket as TestSocket;
    wall.send('hello', { device_id: 'lectern' });
    wall.send('view', { mode: 'projector' });
    other.send('hello', { device_id: 'ta-laptop' });
    other.send('view', { mode: 'projector' });
    student.send('hello', { device_id: 's' });
    await wall.next('snapshot');
    await other.next('snapshot');
    await student.next('snapshot');

    const before = await call('GET', `/courses/${lc.cid}/projector`, { headers: lc.staffHeaders });
    expect(await before.json()).toEqual({ activity_id: null, item: 0, screens: 1 });

    const put = await call('PUT', `/courses/${lc.cid}/projector`, { body: { activity_id: aid, item: 2 }, headers: lc.staffHeaders });
    expect(await put.json()).toEqual({ activity_id: aid, item: 2, screens: 1 });
    expect((await wall.next('projector.cursor')).data).toEqual({ activity_id: aid, item: 2, screens: 1 });

    // The TA's projector and the student heard nothing; the TA has a cursor of their own.
    await new Promise((r) => setTimeout(r, 100));
    expect(cursors(other)).toHaveLength(0);
    expect(cursors(student)).toHaveLength(0);
    const theirs = await call('GET', `/courses/${lc.cid}/projector`, { headers: await bearer(ta) });
    expect(await theirs.json()).toMatchObject({ activity_id: null });
  });

  it('refuses students, strangers, and an activity of another course', async () => {
    const lc = await liveCourse(1);
    const elsewhere = await liveCourse(0);
    const aid = await quick(lc);
    const foreign = await quick(elsewhere);
    const body = { activity_id: aid, item: 0 };

    const asStudent = await call('PUT', `/courses/${lc.cid}/projector`, { body, headers: await bearer(lc.students[0] as { id: string }) });
    expect(asStudent.status).toBe(403);
    const asStranger = await call('PUT', `/courses/${lc.cid}/projector`, { body, headers: elsewhere.staffHeaders });
    expect(asStranger.status).toBe(404);
    const wrong = await call('PUT', `/courses/${lc.cid}/projector`, {
      body: { activity_id: foreign, item: 0 },
      headers: lc.staffHeaders,
    });
    expect(wrong.status).toBe(404);
    expect(await errCode(wrong)).toBe('common.errNotFound');
    const extra = await call('PUT', `/courses/${lc.cid}/projector`, { body: { ...body, prompt: 'x' }, headers: lc.staffHeaders });
    expect(extra.status).toBe(400);
  });
});
