import { describe, expect, it } from 'vitest';
import { setQueryProbe } from '../../src/db';
import { DAY } from '../../src/lib/time';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';
import { d1 } from '../pg';

interface Item {
  kind: string;
  id: string;
  parent_id: string | null;
  title: string;
  deleted_at: number;
  expires_at: number;
  deleted_by: string | null;
}
type Page = { results: Item[]; next_cursor: string | null };

async function setup() {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher);
  const student = await createUser();
  await d1.prepare(`UPDATE users SET display_name = 'Teacher' WHERE id = ?`).bind(teacher.id).run();
  await d1.prepare(`UPDATE users SET display_name = 'Student' WHERE id = ?`).bind(student.id).run();
  await addMember(cid, student, 'student', 1);
  const th = await bearer(teacher);
  const sh = await bearer(student);
  const make = async (path: string, body: unknown, headers = th) => {
    const res = await call('POST', path, { body, headers });
    expect(res.status, await res.clone().text()).toBeLessThan(300);
    return (await res.json<{ id: string }>()).id;
  };
  const remove = async (path: string, headers = th) => {
    const res = await call('DELETE', path, { headers });
    expect(res.status, await res.clone().text()).toBeLessThan(300);
  };
  const list = async (query = '') => {
    const res = await call('GET', `/courses/${cid}/deleted${query}`, { headers: th });
    expect(res.status, await res.clone().text()).toBe(200);
    return res.json<Page>();
  };
  return { teacher, cid, student, th, sh, make, remove, list };
}

/** One of each kind, deleted in this order. */
async function deleteOneOfEach(s: Awaited<ReturnType<typeof setup>>) {
  const folder = await s.make(`/courses/${s.cid}/folders`, { name: 'Folder' });
  const announcement = await s.make(`/courses/${s.cid}/announcements`, { title: 'News', body: 'Body' });
  const topic = await s.make(`/courses/${s.cid}/discussions`, { title: 'Topic', body: 'Body' });
  const kept = await s.make(`/courses/${s.cid}/discussions`, { title: 'Kept', body: 'Body' });
  const reply = await s.make(`/discussions/${kept}/replies`, { body: 'A reply' }, s.sh);
  const assignment = await s.make(`/courses/${s.cid}/assignments`, { title: 'Homework' });
  const attendance = await s.make(`/courses/${s.cid}/attendance`, { title: 'Week 1', mode: 'manual' });
  await s.remove(`/folders/${folder}`);
  await s.remove(`/announcements/${announcement}`);
  await s.remove(`/discussions/${topic}`);
  await s.remove(`/discussions/${kept}/replies/${reply}`, s.sh);
  await s.remove(`/assignments/${assignment}`);
  await s.remove(`/attendance/${attendance}`);
  return { folder, announcement, topic, kept, reply, assignment, attendance };
}

describe('recently deleted', () => {
  it('lists what staff can put back, newest first, in pages; restoring takes a row off', async () => {
    const s = await setup();
    const ids = await deleteOneOfEach(s);
    const all = await s.list();
    expect(all.results.map((r) => [r.kind, r.id, r.title, r.deleted_by])).toEqual([
      ['attendance', ids.attendance, 'Week 1', 'Teacher'],
      ['assignment', ids.assignment, 'Homework', 'Teacher'],
      ['reply', ids.reply, 'A reply', 'Student'],
      ['discussion', ids.topic, 'Topic', 'Teacher'],
      ['announcement', ids.announcement, 'News', 'Teacher'],
      ['folder', ids.folder, 'Folder', null],
    ]);
    expect(all.next_cursor).toBeNull();
    expect(all.results[2]?.parent_id).toBe(ids.kept);
    for (const r of all.results) expect(r.expires_at - r.deleted_at).toBe(30 * DAY);

    const first = await s.list('?limit=4');
    const second = await s.list(`?limit=4&cursor=${first.next_cursor}`);
    expect([...first.results, ...second.results]).toEqual(all.results);
    expect(second.next_cursor).toBeNull();

    for (const path of [
      `/attendance/${ids.attendance}/restore`,
      `/assignments/${ids.assignment}/restore`,
      `/discussions/${ids.kept}/replies/${ids.reply}/restore`,
      `/discussions/${ids.topic}/restore`,
      `/announcements/${ids.announcement}/restore`,
      `/folders/${ids.folder}/restore`,
    ]) {
      const res = await call('POST', path, { headers: s.th });
      expect(res.status, await res.clone().text()).toBe(200);
    }
    expect((await s.list()).results).toEqual([]);
  });

  it('lists activities and schedules, not the sheets a schedule takes with it', async () => {
    const s = await setup();
    const activity = await s.make(`/courses/${s.cid}/activities`, {
      title: 'Q1',
      items: [{ type: 'single', prompt: '?', options: [{ label: 'A' }, { label: 'B', is_correct: true }] }],
    });
    const day = (offset: number) => new Date(Date.now() + offset * DAY).toISOString().slice(0, 10);
    const schedule = await s.make(`/courses/${s.cid}/attendance-schedules`, {
      mode: 'quick',
      start_date: day(2),
      end_date: day(20),
      weekdays: [0, 1, 2, 3, 4, 5, 6],
      time_of_day: '09:10',
    });
    await s.remove(`/activities/${activity}`);
    await s.remove(`/attendance-schedules/${schedule}`);
    const { results } = await s.list();
    expect(results.map((r) => [r.kind, r.id])).toEqual([
      ['schedule', schedule],
      ['activity', activity],
    ]);
    expect(results[0]?.title).toContain('09:10');
    expect(results[1]).toMatchObject({ title: 'Q1', deleted_by: 'Teacher' });
  });

  it("forgets after 30 days, and never shows another course's things", async () => {
    const s = await setup();
    const ids = await deleteOneOfEach(s);
    await d1
      .prepare('UPDATE assignments SET deleted_at = ? WHERE id = ?')
      .bind(Date.now() - 30 * DAY - 1000, ids.assignment)
      .run();
    await d1
      .prepare('UPDATE announcements SET deleted_at = ? WHERE id = ?')
      .bind(Date.now() - 29 * DAY, ids.announcement)
      .run();
    const { results } = await s.list();
    expect(results.map((r) => r.id)).not.toContain(ids.assignment);
    expect(results.at(-1)?.id).toBe(ids.announcement);

    const other = await setup();
    expect((await other.list()).results).toEqual([]);
    const res = await call('GET', `/courses/${s.cid}/deleted`, { headers: other.th });
    expect(res.status).toBe(404);
  });

  it('is for staff only, and refused in an archived course', async () => {
    const s = await setup();
    const ta = await createUser({ role: 'ta' });
    await addMember(s.cid, ta, 'ta');
    expect((await call('GET', `/courses/${s.cid}/deleted`, { headers: s.sh })).status).toBe(403);
    expect((await call('GET', `/courses/${s.cid}/deleted`, { headers: await bearer(ta) })).status).toBe(200);
    expect((await call('GET', `/courses/${s.cid}/deleted`)).status).toBe(401);
    await d1.prepare('UPDATE courses SET archived_at = ? WHERE id = ?').bind(Date.now(), s.cid).run();
    const res = await call('GET', `/courses/${s.cid}/deleted`, { headers: s.th });
    expect([res.status, await errCode(res)]).toEqual([409, 'courses.errArchived']);
  });

  it('costs the sign-in check and one statement', async () => {
    const s = await setup();
    await deleteOneOfEach(s);
    const sent: string[] = [];
    setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
    try {
      expect((await s.list()).results).toHaveLength(6);
    } finally {
      setQueryProbe(undefined);
    }
    console.log(`statements GET /courses/{cid}/deleted: ${sent.length}`);
    expect(sent).toHaveLength(2);
  });
});
