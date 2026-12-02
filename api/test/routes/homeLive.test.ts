/** Home live channel (UserLive): one socket per user, nudged when a course opens or closes something. */
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';
import { closeAndSettle, liveCourse, openSheet, openSocket } from '../helpers/live';

async function homeSocket(user: { id: string }) {
  const t = await call('POST', '/me/live/ticket', { headers: await bearer(user) });
  expect(t.status).toBe(200);
  const { ticket } = await t.json<{ ticket: string }>();
  return { ticket, ...(await openSocket('/me/live/ws', ticket)) };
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

    const sheet = await openSheet(lc);
    for (const ws of [s, t]) expect((await ws.next('home.changed')).data).toEqual({ course_id: lc.cid, kind: 'attendance' });
    await closeAndSettle(lc, sheet.id);
    expect((await s.next('home.changed')).data).toMatchObject({ kind: 'attendance' });
  });

  it('does not nudge people outside the course', async () => {
    const lc = await liveCourse(1);
    const outsider = await createUser();
    const o = (await homeSocket(outsider)).socket;
    if (!o) throw new Error('socket');
    await openSheet(lc);
    await expect(o.next('home.changed', 800)).rejects.toThrow(/timeout/);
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
