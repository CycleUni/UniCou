/** Announcement bodies through the Cache API (SDD §22.77): fewer statements, and nothing a reader may not or no longer see. */
import { afterEach, describe, expect, it } from 'vitest';
import { setQueryProbe } from '../../src/db';
import { d1 } from '../pg';
import { call } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

type Headers = Record<string, string>;
interface Ann {
  id: string;
  title: string;
  body: string;
  rev?: number;
  is_read: boolean;
  author: { display_name: string | null };
}

afterEach(() => {
  setQueryProbe(undefined);
});

/** A course with two students whose announcement is already in the cache, read by the first student. */
async function warm() {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher);
  const [one, two] = [await createUser(), await createUser()];
  await addMember(cid, one, 'student', 1);
  await addMember(cid, two, 'student', 2);
  const th = await bearer(teacher);
  const url = `/courses/${cid}/announcements`;
  const a = await (await call('POST', url, { headers: th, body: { title: 'Exam', body: 'Room 101' } })).json<Ann>();
  const w = { teacher, cid, one, two, th, h1: await bearer(one), h2: await bearer(two), url, id: a.id };
  await list(w.url, w.h1);
  await detail(a.id, w.h1);
  return w;
}
const list = async (url: string, headers: Headers) =>
  (await call('GET', url, { headers })).json<{ results: Ann[]; unread_count: number }>();
const detail = async (id: string, headers: Headers) => (await call('GET', `/announcements/${id}`, { headers })).json<Ann>();

/** The bodies' reads among the statements `send` sends. */
async function bodyReads(send: () => Promise<unknown>): Promise<number> {
  let n = 0;
  setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => (n += q.includes('"body"') ? 1 : 0) });
  await send();
  setQueryProbe(undefined);
  return n;
}

describe('announcement bodies in the cache', () => {
  it('another member reads the same content without the database reading the bodies again', async () => {
    const w = await warm();
    expect(await bodyReads(() => list(w.url, w.h2))).toBe(0);
    expect((await list(w.url, w.h2)).results).toMatchObject([{ id: w.id, title: 'Exam', body: 'Room 101' }]);
  });

  it('an edit, a new announcement and a delete show on the next read', async () => {
    const w = await warm();
    await call('PATCH', `/announcements/${w.id}`, { headers: w.th, body: { rev: 0, body: 'Room 202' } });
    expect((await list(w.url, w.h2)).results[0]?.body).toBe('Room 202');
    expect((await detail(w.id, w.h1)).body).toBe('Room 202');
    await call('POST', w.url, { headers: w.th, body: { title: 'Second', body: 'two' } });
    expect((await list(w.url, w.h1)).results.map((a) => a.body)).toEqual(['two', 'Room 202']);
    await call('DELETE', `/announcements/${w.id}`, { headers: w.th });
    expect((await list(w.url, w.h1)).results.map((a) => a.body)).toEqual(['two']);
    expect((await call('GET', `/announcements/${w.id}`, { headers: w.h1 })).status).toBe(404);
  });

  it('what is a role’s or a reader’s own is never shared: rev, is_read, the unread count', async () => {
    const w = await warm();
    // Staff warmed nothing a student gets, and the other way round.
    expect((await list(w.url, w.th)).results[0]).toMatchObject({ rev: 0, is_read: true });
    expect((await detail(w.id, w.th)).rev).toBe(0);
    await call('PUT', `/announcements/${w.id}/read`, { headers: w.h1 });
    const [mine, theirs] = [await list(w.url, w.h1), await list(w.url, w.h2)];
    expect([mine.unread_count, mine.results[0]?.is_read]).toEqual([0, true]);
    expect([theirs.unread_count, theirs.results[0]?.is_read]).toEqual([1, false]);
    expect(theirs.results[0]).not.toHaveProperty('rev');
    expect(await detail(w.id, w.h2)).not.toHaveProperty('rev');
  });

  it('a renamed author shows at once', async () => {
    const w = await warm();
    await d1.prepare(`UPDATE users SET display_name = 'New Name' WHERE id = ?`).bind(w.teacher.id).run();
    expect((await list(w.url, w.h2)).results[0]?.author.display_name).toBe('New Name');
  });

  it('a removed member, an outsider and a hidden course get 404 while the entry is warm', async () => {
    const w = await warm();
    const outsider = await bearer(await createUser());
    const status = async (h: Headers) => [
      (await call('GET', w.url, { headers: h })).status,
      (await call('GET', `/announcements/${w.id}`, { headers: h })).status,
    ];
    expect(await status(w.h2)).toEqual([200, 200]);
    expect(await status(outsider)).toEqual([404, 404]);
    await d1
      .prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`)
      .bind(w.cid, w.two.id)
      .run();
    expect(await status(w.h2)).toEqual([404, 404]);
    await d1.prepare(`UPDATE courses SET visible_to_students = 0 WHERE id = ?`).bind(w.cid).run();
    expect(await status(w.h1)).toEqual([404, 404]);
    expect(await status(w.th)).toEqual([200, 200]);
  });
});
