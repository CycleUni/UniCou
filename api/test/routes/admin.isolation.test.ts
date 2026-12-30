import { d1 } from '../pg';
/**
 * School admins are confined to their own school on every /admin/* route (docs/04-admin.md §2): reads are filtered,
 * another school's user or course is 404, another school's id is 403 admin.errForbiddenTarget, and a school admin
 * without a school is refused everywhere with admin.errNoSchool. Platform admins keep the whole platform.
 * The status side of every route × {same, other, no school} is also in test/authz/matrix.test.ts.
 */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { bearer, createCourse, createSchool, createUser } from '../helpers/fixtures';

type Page<T> = { results: T[]; next_cursor: string | null };
type AdminUser = { id: string; school: { id: string } | null; updated_at: number };
type AdminCourse = { id: string; archived: boolean };
interface Overview {
  users: { total: number; student: number; teacher: number; school_admin: number; admin: number; banned: number };
  courses: { active: number; archived: number };
  last_7d: { activities: number; attendance_sessions: number; new_users: number };
}

const updatedAt = async (id: string) =>
  (await d1.prepare(`SELECT updated_at FROM users WHERE id = ?`).bind(id).first<{ updated_at: number }>())?.updated_at ?? 0;

/** Two schools, each with a school admin, a teacher with a course and a student; plus a homeless school admin. */
async function world() {
  const tag = crypto.randomUUID().slice(0, 8);
  const mk = async () => {
    const school = await createSchool();
    const admin = await createUser({ role: 'admin', adminScope: 'school', schoolId: school });
    const teacher = await createUser({ role: 'teacher', schoolId: school });
    const student = await createUser({ schoolId: school, email: `s-${tag}-${crypto.randomUUID().slice(0, 4)}@x.edu` });
    // The list searches names, ids and school names; e-mail addresses only for a super admin who asks.
    await d1.prepare('UPDATE users SET display_name = ? WHERE id = ?').bind(`Iso ${tag}`, student.id).run();
    const course = await createCourse(teacher, { title: `Iso ${tag}` });
    return { school, admin, teacher, student, course, h: await bearer(admin) };
  };
  const a = await mk();
  const b = await mk();
  const none = await bearer(await createUser({ role: 'admin', adminScope: 'school' }));
  const platform = await bearer(await createUser({ role: 'admin' }));
  return { tag, a, b, none, platform };
}

describe('school admin isolation', () => {
  it('a school admin without a school is refused on every admin route', async () => {
    const w = await world();
    const reqs: [string, string, unknown?][] = [
      ['GET', '/admin/overview'],
      ['GET', '/admin/stats/active-users'],
      ['GET', '/admin/stats/timeseries'],
      ['GET', '/admin/stats/engagement'],
      ['GET', '/admin/stats/retention'],
      ['GET', '/admin/users'],
      ['PATCH', `/admin/users/${w.a.student.id}`, { expected_updated_at: await updatedAt(w.a.student.id), is_banned: true }],
      ['GET', '/admin/courses'],
      ['GET', `/admin/courses/${w.a.course}`],
      ['PATCH', `/admin/courses/${w.a.course}`, { archived: true }],
      ['GET', '/admin/audit'],
      ['GET', '/admin/schools'],
      ['GET', `/admin/schools/${w.a.school}/periods`],
      ['DELETE', `/admin/schools/${w.a.school}/periods`],
      ['GET', '/admin/settings/periods'],
    ];
    for (const [method, path, body] of reqs) {
      const res = await call(method, path, { headers: w.none, ...(body ? { body } : {}) });
      expect(res.status, `${method} ${path}`).toBe(403);
      expect(await errCode(res), `${method} ${path}`).toBe('admin.errNoSchool');
    }
    // Nothing was changed on the way.
    expect((await d1.prepare(`SELECT is_banned FROM users WHERE id = ?`).bind(w.a.student.id).first())?.is_banned).toBe(0);
    expect((await d1.prepare(`SELECT archived_at FROM courses WHERE id = ?`).bind(w.a.course).first())?.archived_at).toBeNull();
  });

  it('overview counts only the own school; platform admins count everything', async () => {
    const w = await world();
    const o = await (await call('GET', '/admin/overview', { headers: w.a.h })).json<Overview>();
    // school A: its school admin, teacher and student; one course.
    expect(o.users).toMatchObject({ total: 3, student: 1, teacher: 1, school_admin: 1, admin: 0, banned: 0 });
    expect(o.courses).toEqual({ active: 1, archived: 0 });
    expect(o.last_7d.new_users).toBe(3);
    const p = await (await call('GET', '/admin/overview', { headers: w.platform })).json<Overview>();
    expect(p.users.total).toBeGreaterThanOrEqual(8);
    expect(p.courses.active).toBeGreaterThanOrEqual(2);
  });

  it('overview activity counts follow the course owner’s school', async () => {
    const w = await world();
    const t = Date.now();
    await d1
      .prepare(
        `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, code_required, status_changed_at, created_by, created_at) VALUES (?, ?, 'A', 'quick', 'scheduled', 3, 5, 0, ?, ?, ?)`,
      )
      .bind(crypto.randomUUID(), w.b.course, t, w.b.teacher.id, t)
      .run();
    const a = await (await call('GET', '/admin/overview', { headers: w.a.h })).json<Overview>();
    const b = await (await call('GET', '/admin/overview', { headers: w.b.h })).json<Overview>();
    expect(a.last_7d.attendance_sessions).toBe(0);
    expect(b.last_7d.attendance_sessions).toBe(1);
  });

  it('user list: own school only; another school_id is refused', async () => {
    const w = await world();
    const list = await (await call('GET', `/admin/users?q=${w.tag}`, { headers: w.a.h })).json<Page<AdminUser>>();
    expect(list.results.map((u) => u.id)).toEqual([w.a.student.id]);
    const all = await (await call('GET', '/admin/users?limit=100', { headers: w.a.h })).json<Page<AdminUser>>();
    expect(all.results.every((u) => u.school?.id === w.a.school)).toBe(true);
    expect((await call('GET', `/admin/users?school_id=${w.a.school}`, { headers: w.a.h })).status).toBe(200);
    const foreign = await call('GET', `/admin/users?school_id=${w.b.school}`, { headers: w.a.h });
    expect(foreign.status).toBe(403);
    expect(await errCode(foreign)).toBe('admin.errForbiddenTarget');
    // Platform admins still see both schools and may filter by either.
    const p = await (await call('GET', `/admin/users?q=${w.tag}`, { headers: w.platform })).json<Page<AdminUser>>();
    expect(new Set(p.results.map((u) => u.id))).toEqual(new Set([w.a.student.id, w.b.student.id]));
    const pb = await (
      await call('GET', `/admin/users?q=${w.tag}&school_id=${w.b.school}`, { headers: w.platform })
    ).json<Page<AdminUser>>();
    expect(pb.results.map((u) => u.id)).toEqual([w.b.student.id]);
  });

  it('user edit: own school only; another school’s account is 404 and unchanged', async () => {
    const w = await world();
    const patch = async (h: Record<string, string>, id: string) =>
      call('PATCH', `/admin/users/${id}`, { body: { expected_updated_at: await updatedAt(id), is_banned: true }, headers: h });
    expect((await patch(w.a.h, w.a.student.id)).status).toBe(200);
    const foreign = await patch(w.a.h, w.b.student.id);
    expect(foreign.status).toBe(404);
    expect(await errCode(foreign)).toBe('common.errNotFound');
    // Accounts with no school are outside every school admin's reach too.
    const homeless = await createUser();
    expect((await patch(w.a.h, homeless.id)).status).toBe(404);
    expect((await d1.prepare(`SELECT is_banned FROM users WHERE id = ?`).bind(w.b.student.id).first())?.is_banned).toBe(0);
    expect((await patch(w.platform, w.b.student.id)).status).toBe(200);
  });

  it('course list, detail and archive: own school only', async () => {
    const w = await world();
    const list = await (await call('GET', `/admin/courses?q=${w.tag}`, { headers: w.a.h })).json<Page<AdminCourse>>();
    expect(list.results.map((c) => c.id)).toEqual([w.a.course]);
    expect((await call('GET', `/admin/courses/${w.a.course}`, { headers: w.a.h })).status).toBe(200);
    const detail = await call('GET', `/admin/courses/${w.b.course}`, { headers: w.a.h });
    expect(detail.status).toBe(404);
    expect(await errCode(detail)).toBe('common.errNotFound');
    const own = await call('PATCH', `/admin/courses/${w.a.course}`, { body: { archived: true }, headers: w.a.h });
    expect(await own.json()).toMatchObject({ id: w.a.course, archived: true });
    expect((await call('PATCH', `/admin/courses/${w.b.course}`, { body: { archived: true }, headers: w.a.h })).status).toBe(404);
    expect((await d1.prepare(`SELECT archived_at FROM courses WHERE id = ?`).bind(w.b.course).first())?.archived_at).toBeNull();
    // A course whose teacher has no school belongs to no school admin.
    const loose = await createCourse(await createUser({ role: 'teacher' }));
    expect((await call('GET', `/admin/courses/${loose}`, { headers: w.a.h })).status).toBe(404);
    // Platform admins see and manage every course.
    const p = await (await call('GET', `/admin/courses?q=${w.tag}`, { headers: w.platform })).json<Page<AdminCourse>>();
    expect(new Set(p.results.map((c) => c.id))).toEqual(new Set([w.a.course, w.b.course]));
    expect((await call('GET', `/admin/courses/${loose}`, { headers: w.platform })).status).toBe(200);
    expect((await call('PATCH', `/admin/courses/${w.b.course}`, { body: { archived: true }, headers: w.platform })).status).toBe(200);
  });

  it('a course imported for a school is that school’s, whoever teaches it', async () => {
    const w = await world();
    const loose = await createUser({ role: 'teacher' });
    const imported = await createCourse(w.b.teacher, { title: `Iso ${w.tag}` });
    const byLoose = await createCourse(loose, { title: `Iso ${w.tag}` });
    await d1.prepare('UPDATE courses SET school_id = ? WHERE id IN (?, ?)').bind(w.a.school, imported, byLoose).run();
    const ids = async (h: Record<string, string>) =>
      new Set((await (await call('GET', `/admin/courses?q=${w.tag}`, { headers: h })).json<Page<AdminCourse>>()).results.map((c) => c.id));
    expect(await ids(w.a.h)).toEqual(new Set([w.a.course, imported, byLoose]));
    expect(await ids(w.b.h)).toEqual(new Set([w.b.course]));
    const active = async (h: Record<string, string>) =>
      (await (await call('GET', '/admin/overview', { headers: h })).json<Overview>()).courses.active;
    expect([await active(w.a.h), await active(w.b.h)]).toEqual([3, 1]);
    const archive = (h: Record<string, string>) => call('PATCH', `/admin/courses/${imported}`, { body: { archived: true }, headers: h });
    expect((await call('GET', `/admin/courses/${imported}`, { headers: w.b.h })).status).toBe(404);
    expect((await archive(w.b.h)).status).toBe(404);
    expect((await archive(w.a.h)).status).toBe(200);
  });

  it('schools, periods and statistics: own school only', async () => {
    const w = await world();
    const schools = await (await call('GET', '/admin/schools', { headers: w.a.h })).json<{ results: { id: string }[] }>();
    expect(schools.results.map((s) => s.id)).toEqual([w.a.school]);
    expect((await call('GET', `/admin/schools/${w.a.school}/periods`, { headers: w.a.h })).status).toBe(200);
    expect(await errCode(await call('GET', `/admin/schools/${w.b.school}/periods`, { headers: w.a.h }))).toBe('admin.errForbiddenTarget');
    for (const path of ['/admin/stats/timeseries', '/admin/stats/engagement', '/admin/stats/retention']) {
      const own = await call('GET', path, { headers: w.a.h });
      expect(own.status, path).toBe(200);
      expect((await own.json<{ school_id: string }>()).school_id, path).toBe(w.a.school);
      expect(await errCode(await call('GET', `${path}?school_id=${w.b.school}`, { headers: w.a.h })), path).toBe(
        'admin.errForbiddenTarget',
      );
    }
    expect(await errCode(await call('GET', `/admin/stats/active-users?school_id=${w.b.school}`, { headers: w.a.h }))).toBe(
      'admin.errForbiddenTarget',
    );
    expect((await call('GET', '/admin/settings/periods', { headers: w.a.h })).status).toBe(403);
    // Their school's log, without addresses; never another school's.
    const log = await (await call('GET', '/admin/audit', { headers: w.a.h })).json<{ results: Record<string, unknown>[] }>();
    for (const row of log.results) expect(row).not.toHaveProperty('ip');
    expect(await errCode(await call('GET', `/admin/audit?school_id=${w.b.school}`, { headers: w.a.h }))).toBe('admin.errForbiddenTarget');
  });
});
