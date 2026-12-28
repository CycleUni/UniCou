/**
 * SDD §12.2: the read endpoints on the Cache API beyond the course statistics, and the edits that must make them (and the
 * statistics) miss. Every body is read twice: a hit has to equal what was computed, a miss after an edit has to show it.
 */
import { describe, expect, it } from 'vitest';
import { d1 } from '../pg';
import { call, testEnv } from '../helpers/app';
import { addMember, bearer, createSchool, createUser } from '../helpers/fixtures';
import { answer, checkIn, closeAndSettle, createQuestion, drainAlarms, liveCourse, openSheet, opt, playQuestion } from '../helpers/live';

type Headers = Record<string, string>;
type Json = Record<string, unknown>;

async function read(path: string, headers: Headers = {}) {
  const res = await call('GET', path, { headers });
  expect(res.status, path).toBe(200);
  return { edge: res.headers.get('X-Edge-Cache'), control: res.headers.get('Cache-Control'), body: await res.json<Json>() };
}

/** Miss, then a hit with the same body, neither of which a browser may keep. */
async function warm(path: string, headers: Headers): Promise<Json> {
  const first = await read(path, headers);
  const second = await read(path, headers);
  expect([path, first.edge, second.edge]).toEqual([path, 'miss', 'hit']);
  expect([first.control, second.control]).toEqual(['private, no-store', 'private, no-store']);
  expect(second.body).toEqual(first.body);
  return first.body;
}

/** A course with one closed question in a folder: student 0 answered it. */
async function played() {
  const lc = await liveCourse(2);
  const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
  const h = lc.staffHeaders;
  const made = await call('POST', `/courses/${lc.cid}/folders`, { headers: h, body: { name: 'Week 1' } });
  const folder = (await made.json<{ id: string }>()).id;
  const q = await createQuestion(lc, { folder_id: folder });
  await playQuestion(lc, q);
  expect((await answer(s1, q, { options: [opt(q, 'B')] })).status).toBe(200);
  const close = async () => {
    expect((await call('POST', `/activities/${q.id}/close`, { headers: h })).status).toBe(200);
    await drainAlarms(lc.stub);
  };
  return { lc, h, s1, s2, q, folder, close, course: `/courses/${lc.cid}` };
}

const send = async (method: string, path: string, headers: Headers, body?: unknown) => {
  const res = await call(method, path, { headers, ...(body === undefined ? {} : { body }) });
  expect(res.status, `${method} ${path} ${await res.clone().text()}`).toBeLessThan(300);
  return res;
};

describe('edits that show in the statistics', () => {
  it('a folder renamed, deleted or restored', async () => {
    const { h, s1, folder, close, course } = await played();
    await close();
    const mine = await bearer(s1);
    const names = async () => {
      const staff = (await read(`${course}/stats/folders`, h)).body;
      const own = (await read(`${course}/me/stats`, mine)).body;
      return [staff.results ?? staff.folders, own.folders].map((l) => (l as { folder_name: string | null }[]).map((f) => f.folder_name));
    };
    expect(await names()).toEqual([['Week 1'], ['Week 1']]);
    await send('PATCH', `/folders/${folder}`, h, { name: 'Intro' });
    expect(await names()).toEqual([['Intro'], ['Intro']]);
    const rev = () => d1.prepare('SELECT stats_rev FROM courses WHERE id = ?').bind(course.slice(9)).first<{ stats_rev: number }>();
    for (const [method, path] of [
      ['DELETE', `/folders/${folder}`],
      ['POST', `/folders/${folder}/restore`],
    ] as const) {
      const before = (await rev())?.stats_rev ?? 0;
      await send(method, path, h);
      expect([method, (await rev())?.stats_rev]).toEqual([method, before + 1]);
    }
  });

  it('a closed question moved to another folder or retitled; a stale or draft edit leaves the cache alone', async () => {
    const { lc, h, q, close, course } = await played();
    await close();
    const rev = async () => (await read(`/activities/${q.id}`, h)).body.rev as number;
    await warm(`${course}/stats/folders`, h);
    await send('PUT', `/activities/${q.id}`, h, { rev: await rev(), folder_id: null });
    const moved = JSON.stringify(await warm(`${course}/stats/folders`, h));
    expect(moved).not.toContain('Week 1');
    const [session] = (await read(`${course}/class-sessions`, h)).body.items as { id: string }[];
    const report = `${course}/class-sessions/${session?.id}/report`;
    await warm(report, h);
    await send('PUT', `/activities/${q.id}`, h, { rev: await rev(), title: 'Renamed' });
    expect(JSON.stringify(await warm(report, h))).toContain('Renamed');

    expect((await call('PUT', `/activities/${q.id}`, { headers: h, body: { rev: 0, title: 'Stale' } })).status).toBe(409);
    const draft = await createQuestion(lc);
    const { body } = await read(`/activities/${draft.id}`, h);
    await send('PUT', `/activities/${draft.id}`, h, { rev: body.rev, title: 'Draft' });
    expect((await read(report, h)).edge).toBe('hit');
  });
});

describe('newly cached endpoints', () => {
  it('class sessions: shared by the staff, dropped when the class ends', async () => {
    const { lc, h, close, course } = await played();
    await close();
    const path = `${course}/class-sessions`;
    const before = (await warm(path, h)).items as Json[];
    expect(before).toMatchObject([{ activity_count: 1, ended_at: null }]);
    const ta = await createUser({ role: 'ta' });
    await addMember(lc.cid, ta, 'ta');
    expect((await read(path, await bearer(ta))).edge).toBe('hit');
    await send('POST', `${course}/class-sessions/current/end`, h);
    expect(((await read(path, h)).body.items as Json[])[0]?.ended_at).toEqual(expect.any(Number));
    // Students are refused before the cache is looked at.
    expect((await call('GET', path, { headers: await bearer(lc.students[0] ?? lc.teacher) })).status).toBe(403);
  });

  it('calibration: recomputed when a question closes', async () => {
    const { h, close, course } = await played();
    await warm(`${course}/calibration`, h);
    await close();
    expect((await read(`${course}/calibration`, h)).edge).toBe('miss');
  });

  it('activity statistics: only for staff and only once closed; a new key shows at once', async () => {
    const { h, s1, q, close } = await played();
    const path = `/activities/${q.id}/stats`;
    for (let i = 0; i < 2; i++) expect(await read(path, h)).toMatchObject({ edge: null, body: { source: 'live' } });
    await close();
    expect(await warm(path, h)).toMatchObject({ source: 'd1', phase: 'closed', stats: { answered_count: 1 } });
    // A student's answer depends on what has been shown to them: refused, and never the staff copy.
    const mine = await bearer(s1);
    expect((await call('GET', path, { headers: mine })).status).toBe(403);
    await send('PATCH', `/activities/${q.id}/live`, h, { revealed: true });
    const shown = await read(path, mine);
    expect(shown.edge).toBeNull();
    expect(JSON.stringify(shown.body)).not.toContain('answered_user_ids');
    // Taken again: the live numbers, not the closed copy.
    await send('POST', `/activities/${q.id}/open`, h, {});
    expect(await read(path, h)).toMatchObject({ edge: null, body: { source: 'live' } });
  });

  it("own attendance: one entry per student, dropped by a teacher's correction; the history switch still decides", async () => {
    const { lc, h, s1, s2, course } = await played();
    const sheet = await openSheet(lc);
    expect((await checkIn(lc, s1, sheet.id)).status).toBe(200);
    await closeAndSettle(lc, sheet.id);
    const path = `${course}/me/attendance`;
    const [h1, h2] = [await bearer(s1), await bearer(s2)];
    expect(await warm(path, h1)).toMatchObject({ summary: { on_time: 1, absent: 0 } });
    expect(await warm(path, h2)).toMatchObject({ summary: { on_time: 0, absent: 1 } });
    const record = (await read(`/attendance/${sheet.id}/records/${s2.id}`, h)).body;
    await send('PATCH', `/attendance/${sheet.id}/records/${s2.id}`, h, { rev: record.rev, status: 'late' });
    expect(await read(path, h2)).toMatchObject({ edge: 'miss', body: { summary: { late: 1, absent: 0 } } });
    const { rev } = (await read(course, h)).body;
    await send('PATCH', course, h, { rev, student_history_enabled: false });
    expect((await call('GET', path, { headers: h1 })).status).toBe(403);
  });

  it('school list: shared by everyone, dropped by any change to the schools', async () => {
    const admin = await bearer(await createUser({ role: 'admin', adminScope: 'super' }));
    const name = `Edge ${crypto.randomUUID()}`;
    const { id } = await (await send('POST', '/admin/schools', admin, { name })).json<{ id: string }>();
    const list = async () => {
      const r = await read('/schools');
      expect(r.control).toBe('public, max-age=60');
      return { edge: r.edge, name: (r.body.results as { id: string; name: string }[]).find((s) => s.id === id)?.name };
    };
    expect([await list(), await list()]).toEqual([
      { edge: 'miss', name },
      { edge: 'hit', name },
    ]);
    await send('PATCH', `/admin/schools/${id}`, admin, { name: `${name} 2` });
    expect(await list()).toEqual({ edge: 'miss', name: `${name} 2` });
    await send('DELETE', `/admin/schools/${id}`, admin);
    expect(await list()).toEqual({ edge: 'miss', name: undefined });
  });

  it('school list: a school the registry switched off is offered again once unlinked', async () => {
    const admin = await bearer(await createUser({ role: 'admin', adminScope: 'super' }));
    const id = await createSchool(`Off ${crypto.randomUUID()}`);
    await d1.prepare(`UPDATE schools SET uniauth_id = ?, uniauth_active = 0 WHERE id = ?`).bind(crypto.randomUUID(), id).run();
    const env = testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: {} as never });
    const listed = async () =>
      (await (await call('GET', '/schools', { env })).json<{ results: { id: string }[] }>()).results.some((s) => s.id === id);
    expect(await listed()).toBe(false);
    expect((await call('PUT', `/admin/schools/${id}/uniauth`, { headers: admin, body: { uniauth_id: null }, env })).status).toBe(200);
    expect(await listed()).toBe(true);
  });
});
