import { d1 } from '../pg';
/** Course archive (SDD §22.11): owner-only archive/unarchive, list filtering, home/timetable exclusion, read-only refusals. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { scheduledAttendanceOpen } from '../../src/jobs/scheduledAttendance';
import { taipeiWeekday } from '../../src/services/courses/meetings';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createUser } from '../helpers/fixtures';
import {
  answer,
  clock,
  connect,
  createQuestion,
  d1Activity,
  d1Sheet,
  drainAlarms,
  liveCourse,
  openSheet,
  opt,
  playQuestion,
  unitPhase,
  type LiveCourse,
} from '../helpers/live';

interface CourseJson {
  id: string;
  rev: number;
  archived_at: number | null;
  updated_at: number;
  join_code: string | null;
}

const archive = (lc: LiveCourse, headers = lc.staffHeaders) => call('POST', `/courses/${lc.cid}/archive`, { headers });
const unarchive = (lc: LiveCourse, headers = lc.staffHeaders) => call('POST', `/courses/${lc.cid}/unarchive`, { headers });

async function listIds(headers: Record<string, string>, query = ''): Promise<string[]> {
  const res = await call('GET', `/courses${query}`, { headers });
  expect(res.status).toBe(200);
  return (await res.json<{ results: { id: string; archived_at: number | null }[] }>()).results.map((r) => r.id);
}

async function auditCount(cid: string, action: string): Promise<number> {
  const row = await d1
    .prepare(`SELECT COUNT(*) AS n FROM audit_events WHERE course_id = ? AND action = ?`)
    .bind(cid, action)
    .first<{ n: number }>();
  return row?.n ?? 0;
}

describe('POST /courses/{cid}/archive | /unarchive', () => {
  it('owner archives and unarchives; both are idempotent and return the course', async () => {
    const lc = await liveCourse(1);
    const before = await (await call('GET', `/courses/${lc.cid}`, { headers: lc.staffHeaders })).json<CourseJson>();
    expect(before.archived_at).toBeNull();

    const res = await archive(lc);
    expect(res.status).toBe(200);
    const archived = await res.json<CourseJson>();
    expect(archived).toMatchObject({ id: lc.cid, rev: before.rev + 1 });
    expect(archived.archived_at).toBeGreaterThan(0);
    expect(archived.join_code).toBe(before.join_code); // join code kept, joining refused while archived

    const again = await archive(lc);
    expect(again.status).toBe(200);
    expect(await again.json()).toEqual(archived);
    expect(await auditCount(lc.cid, 'course.archive')).toBe(1);

    const detail = await (await call('GET', `/courses/${lc.cid}`, { headers: lc.staffHeaders })).json<CourseJson>();
    expect(detail.archived_at).toBe(archived.archived_at);
    // students still read the course, archived_at included
    const st = await (await call('GET', `/courses/${lc.cid}`, { headers: await bearer(lc.students[0] ?? lc.teacher) })).json<CourseJson>();
    expect(st.archived_at).toBe(archived.archived_at);

    const un = await unarchive(lc);
    expect(un.status).toBe(200);
    const active = await un.json<CourseJson>();
    expect(active).toMatchObject({ archived_at: null, rev: before.rev + 2 });
    const un2 = await unarchive(lc);
    expect(await un2.json()).toEqual(active);
    expect(await auditCount(lc.cid, 'course.unarchive')).toBe(1);
  });

  it('TA and students are forbidden; outsiders get 404', async () => {
    const lc = await liveCourse(1);
    const ta = await createUser({ role: 'ta' });
    await addMember(lc.cid, ta, 'ta');
    const th = await bearer(ta);
    const sh = await bearer(lc.students[0] ?? ta);
    expect(await errCode(await archive(lc, th))).toBe('common.errForbidden');
    expect(await errCode(await archive(lc, sh))).toBe('common.errForbidden');
    expect((await archive(lc, await bearer(await createUser({ role: 'teacher' })))).status).toBe(404);
    expect((await archive(lc)).status).toBe(200);
    expect(await errCode(await unarchive(lc, th))).toBe('common.errForbidden');
    expect(await errCode(await unarchive(lc, sh))).toBe('common.errForbidden');
  });

  it('GET /courses: active by default, archived=true lists only archived courses', async () => {
    const lc = await liveCourse(1);
    const other = await call('POST', '/courses', { headers: lc.staffHeaders, body: { title: 'Other' } });
    const otherId = (await other.json<{ id: string }>()).id;
    const sh = await bearer(lc.students[0] ?? lc.teacher);
    expect(await listIds(lc.staffHeaders)).toEqual(expect.arrayContaining([lc.cid, otherId]));
    expect(await listIds(lc.staffHeaders, '?archived=true')).toEqual([]);

    expect((await archive(lc)).status).toBe(200);
    expect(await listIds(lc.staffHeaders)).toEqual([otherId]);
    expect(await listIds(lc.staffHeaders, '?archived=false')).toEqual([otherId]);
    expect(await listIds(lc.staffHeaders, '?archived=true')).toEqual([lc.cid]);
    expect(await listIds(sh)).toEqual([]);
    expect(await listIds(sh, '?archived=true')).toEqual([lc.cid]);
    const archivedList = await (await call('GET', '/courses?archived=true', { headers: sh })).json<{ results: CourseJson[] }>();
    expect(archivedList.results[0]?.archived_at).toBeGreaterThan(0);

    expect((await call('GET', '/courses?archived=yes', { headers: sh })).status).toBe(400);

    expect((await unarchive(lc)).status).toBe(200);
    expect(await listIds(sh)).toEqual([lc.cid]);
    expect(await listIds(sh, '?archived=true')).toEqual([]);
  });

  it('GET /me/home excludes archived courses (today, live, todo, announcements)', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0];
    if (!student) throw new Error('fixture');
    const wd = taipeiWeekday(clock());
    await call('PUT', `/courses/${lc.cid}/meetings`, {
      body: { meetings: [{ weekday: wd, period_from: 1, period_to: 1 }] },
      headers: lc.staffHeaders,
    });
    await call('POST', `/courses/${lc.cid}/announcements`, { headers: lc.staffHeaders, body: { title: 'Hello', body: 'x' } });
    await call('POST', `/courses/${lc.cid}/assignments`, {
      body: { title: 'HW', status: 'published', due_at: clock() + 86_400_000 },
      headers: lc.staffHeaders,
    });
    await openSheet(lc);
    const sh = await bearer(student);
    type Home = { live: unknown[]; today: unknown[]; todo: unknown[]; announcements: unknown[]; unread_count: number };
    const h1 = await (await call('GET', '/me/home', { headers: sh })).json<Home>();
    expect([h1.live.length, h1.today.length, h1.todo.length, h1.announcements.length, h1.unread_count]).toEqual([1, 1, 1, 1, 1]);

    expect((await archive(lc)).status).toBe(200);
    const h2 = await (await call('GET', '/me/home', { headers: sh })).json<Home>();
    expect(h2).toMatchObject({ live: [], today: [], todo: [], announcements: [], unread_count: 0 });
    const staff = await (await call('GET', '/me/home', { headers: lc.staffHeaders })).json<Home>();
    expect(staff).toMatchObject({ live: [], today: [], todo: [], announcements: [] });
  });

  it('archive closes live units (data kept, DO still usable after unarchive) and cancels scheduled attendance', async () => {
    const lc = await liveCourse(2);
    const [s1, s2] = lc.students;
    if (!s1 || !s2) throw new Error('fixture');
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    expect((await answer(s1, q, { options: [opt(q, 'B')] })).status).toBe(200);
    const sheet = await openSheet(lc);
    const scheduledId = crypto.randomUUID();
    const t = Date.now();
    await d1
      .prepare(
        `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, scheduled_open_at, status_changed_at, created_by, created_at)
       VALUES (?, ?, 'S', 'quick', 'scheduled', 3, 5, ?, ?, ?, ?)`,
      )
      .bind(scheduledId, lc.cid, t + 86_400_000, t, lc.teacher.id, t)
      .run();
    const sock = (await connect(lc, s2)).socket;

    expect((await archive(lc)).status).toBe(200);
    expect((await sock?.closed)?.code).toBe(4010);
    expect(await unitPhase(lc.stub, q.id)).not.toBe('open');
    expect(await unitPhase(lc.stub, sheet.id)).not.toBe('open');
    expect((await d1Sheet(scheduledId))?.status).toBe('cancelled');
    await drainAlarms(lc.stub);
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', close_reason: 'manual', response_count: 1 });
    expect(await d1Sheet(sheet.id)).toMatchObject({ status: 'closed', close_reason: 'manual' });

    // reads stay allowed
    expect((await call('GET', `/attendance/${sheet.id}/records`, { headers: lc.staffHeaders })).status).toBe(200);
    expect((await call('GET', `/courses/${lc.cid}/activities`, { headers: lc.staffHeaders })).status).toBe(200);
    expect((await call('GET', `/courses/${lc.cid}/attendance`, { headers: lc.staffHeaders })).status).toBe(200);

    // unarchive: cancelled schedules stay cancelled, the course can go live again
    expect((await unarchive(lc)).status).toBe(200);
    expect((await d1Sheet(scheduledId))?.status).toBe('cancelled');
    const reopened = await call('POST', `/activities/${q.id}/open`, { headers: lc.staffHeaders });
    expect(reopened.status).toBe(200);
  });

  it('the scheduler cancels due sheets of an archived course instead of opening them', async () => {
    const lc = await liveCourse(1);
    expect((await archive(lc)).status).toBe(200);
    const id = crypto.randomUUID();
    const t = clock();
    await d1
      .prepare(
        `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, scheduled_open_at, status_changed_at, created_by, created_at)
       VALUES (?, ?, 'S', 'quick', 'scheduled', 3, 5, ?, ?, ?, ?)`,
      )
      .bind(id, lc.cid, t - 1000, t, lc.teacher.id, t)
      .run();
    await scheduledAttendanceOpen(env);
    expect((await d1Sheet(id))?.status).toBe('cancelled');
  });

  it('read-only: join, attendance, activities, announcements, assignments, draws and settings are refused with courses.errArchived', async () => {
    const lc = await liveCourse(1);
    const h = lc.staffHeaders;
    const q = await createQuestion(lc);
    const closedSheet = await call('POST', `/courses/${lc.cid}/attendance`, { body: { mode: 'quick', open: false }, headers: h });
    expect(closedSheet.status).toBe(201);
    const sheetId = (await closedSheet.json<{ id: string }>()).id;
    expect((await call('POST', `/courses/${lc.cid}/join-code`, { headers: h })).status).toBe(200);
    const course = await (await call('GET', `/courses/${lc.cid}`, { headers: h })).json<CourseJson>();
    expect(course.join_code).not.toBeNull();
    expect((await archive(lc)).status).toBe(200);

    const refused: [string, string, unknown?][] = [
      ['POST', `/courses/${lc.cid}/attendance`, { mode: 'quick' }],
      ['POST', `/attendance/${sheetId}/open`, {}],
      ['POST', `/courses/${lc.cid}/attendance-schedules`, {}],
      ['POST', `/courses/${lc.cid}/activities`, { title: 'Q2', items: [{ type: 'text', prompt: 'x', options: [] }] }],
      ['POST', `/courses/${lc.cid}/quick`, {}],
      ['POST', `/activities/${q.id}/open`, {}],
      ['POST', `/activities/${q.id}/duplicate`],
      ['POST', `/courses/${lc.cid}/announcements`, { title: 'A', body: 'b' }],
      ['POST', `/courses/${lc.cid}/assignments`, { title: 'HW' }],
      ['POST', `/courses/${lc.cid}/draws`, { scope: 'all', count: 1 }],
      ['PATCH', `/courses/${lc.cid}`, { rev: course.rev + 1, title: 'New' }],
      ['PUT', `/courses/${lc.cid}/meetings`, { meetings: [] }],
      ['POST', `/courses/${lc.cid}/join-code`],
      ['POST', `/courses/${lc.cid}/folders`, { name: 'F' }],
    ];
    for (const [method, path, body] of refused) {
      const res = await call(method, path, { headers: h, ...(body !== undefined ? { body } : {}) });
      expect([path, res.status, await errCode(res)]).toEqual([path, 409, 'courses.errArchived']);
    }

    // joining by code
    const newcomer = await createUser();
    const join = await call('POST', '/courses/join', { body: { code: course.join_code }, headers: await bearer(newcomer) });
    expect(join.status).toBe(409);
    expect(await errCode(join)).toBe('courses.errArchived');

    // after unarchive the same writes work again
    expect((await unarchive(lc)).status).toBe(200);
    expect((await call('POST', `/courses/${lc.cid}/announcements`, { headers: h, body: { title: 'A', body: 'b' } })).status).toBe(201);
    expect((await call('POST', '/courses/join', { body: { code: course.join_code }, headers: await bearer(newcomer) })).status).toBe(201);
  });

  it('an archived course can still be deleted', async () => {
    const lc = await liveCourse(1);
    expect((await archive(lc)).status).toBe(200);
    expect((await call('DELETE', `/courses/${lc.cid}`, { headers: lc.staffHeaders })).status).toBe(204);
    expect((await call('GET', `/courses/${lc.cid}`, { headers: lc.staffHeaders })).status).toBe(404);
    expect(await listIds(lc.staffHeaders, '?archived=true')).toEqual([]);
  });
});
