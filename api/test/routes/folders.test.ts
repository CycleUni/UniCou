import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

type Folder = { id: string; name: string; sort: number };

describe('folders (T-CRS-04)', () => {
  it('staff create, rename, reorder and delete; members list', async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    const s = await createUser();
    await addMember(cid, s, 'student', 1);
    const h = await bearer(t);

    const a = await (await call('POST', `/courses/${cid}/folders`, { body: { name: '第一章' }, headers: h })).json<Folder>();
    const b = await (await call('POST', `/courses/${cid}/folders`, { body: { name: '第二章' }, headers: h })).json<Folder>();
    expect([a.sort, b.sort]).toEqual([0, 1]);

    expect((await call('PATCH', `/folders/${a.id}`, { body: { name: '緒論', sort: 5 }, headers: h })).status).toBe(200);
    const list = await (await call('GET', `/courses/${cid}/folders`, { headers: await bearer(s) })).json<{ results: Folder[] }>();
    expect(list.results.map((f) => f.name)).toEqual(['第二章', '緒論']);

    expect((await call('POST', `/courses/${cid}/folders`, { body: { name: 'x' }, headers: await bearer(s) })).status).toBe(403);
    expect((await call('PATCH', `/folders/${a.id}`, { body: { name: 'x' }, headers: await bearer(s) })).status).toBe(403);

    expect((await call('DELETE', `/folders/${a.id}`, { headers: h })).status).toBe(204);
    expect((await call('DELETE', `/folders/${a.id}`, { headers: h })).status).toBe(404);
    const after = await (await call('GET', `/courses/${cid}/folders`, { headers: h })).json<{ results: Folder[] }>();
    expect(after.results.map((f) => f.id)).toEqual([b.id]);
  });

  it("another course's owner cannot touch the folder", async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    const f = await (await call('POST', `/courses/${cid}/folders`, { body: { name: 'x' }, headers: await bearer(t) })).json<Folder>();
    const other = await createUser({ role: 'teacher' });
    await createCourse(other);
    expect((await call('PATCH', `/folders/${f.id}`, { body: { name: 'y' }, headers: await bearer(other) })).status).toBe(404);
  });

  it('rejects empty updates and long names', async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    const h = await bearer(t);
    expect((await call('POST', `/courses/${cid}/folders`, { body: { name: 'x'.repeat(51) }, headers: h })).status).toBe(400);
    const f = await (await call('POST', `/courses/${cid}/folders`, { body: { name: 'ok' }, headers: h })).json<Folder>();
    expect((await call('PATCH', `/folders/${f.id}`, { body: {}, headers: h })).status).toBe(400);
  });
});
