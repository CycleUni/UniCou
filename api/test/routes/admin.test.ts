import { d1 } from '../pg';
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { nowSeconds } from '../../src/lib/time';
import { issueSession } from '../../src/services/accounts/sessions';
import { call, errCode } from '../helpers/app';
import { bearer, createCourse, createSchool, createUser } from '../helpers/fixtures';

type AdminUser = { id: string; role: string; is_banned: boolean; updated_at: number };
type Page<T> = { results: T[]; next_cursor: string | null };

async function adminHeaders(adminScope?: 'super' | 'platform' | 'school') {
  const a = await createUser({ role: 'admin', ...(adminScope ? { adminScope } : {}) });
  return { a, h: await bearer(a) };
}
async function current(id: string) {
  return (await d1.prepare(`SELECT updated_at FROM users WHERE id = ?`).bind(id).first<{ updated_at: number }>())?.updated_at ?? 0;
}

describe('admin routes', () => {
  it('only global admins get in', async () => {
    for (const role of ['student', 'ta', 'teacher'] as const) {
      const u = await createUser({ role });
      expect((await call('GET', '/admin/users', { headers: await bearer(u) })).status).toBe(403);
    }
    expect((await call('GET', '/admin/users')).status).toBe(401);
  });

  it('lists users with filters and cursor paging', async () => {
    const { h } = await adminHeaders('super');
    const tag = crypto.randomUUID().slice(0, 8);
    for (let i = 0; i < 3; i++) await createUser({ email: `t-${tag}-${i}@school.edu`, role: 'teacher' });
    await createUser({ email: `s-${tag}@school.edu` });
    // E-mail addresses are searchable only by a super admin who asks (show_email=true).
    const p1 = await (
      await call('GET', `/admin/users?q=${tag}&show_email=true&role=teacher&limit=2`, { headers: h })
    ).json<Page<AdminUser>>();
    expect(p1.results).toHaveLength(2);
    const p2 = await (
      await call('GET', `/admin/users?q=${tag}&show_email=true&role=teacher&limit=2&cursor=${p1.next_cursor ?? ''}`, { headers: h })
    ).json<Page<AdminUser>>();
    expect(p2.results).toHaveLength(1);
    expect(new Set([...p1.results, ...p2.results].map((u) => u.id)).size).toBe(3);
    // LIKE wildcards in q are literal
    expect((await (await call('GET', `/admin/users?q=%25`, { headers: h })).json<Page<AdminUser>>()).results).toEqual([]);
  });

  it('searches e-mail addresses only for a super admin who asks; ids and names always', async () => {
    const tag = crypto.randomUUID().slice(0, 8);
    const target = await createUser({ email: `mail-${tag}@school.edu` });
    await d1.prepare('UPDATE users SET display_name = ? WHERE id = ?').bind(`Name ${tag}x`, target.id).run();
    const ids = async (h: Record<string, string>, query: string) =>
      (await (await call('GET', `/admin/users?${query}`, { headers: h })).json<Page<AdminUser>>()).results.map((u) => u.id);
    const sup = (await adminHeaders('super')).h;
    const platform = (await adminHeaders('platform')).h;
    expect(await ids(sup, `q=mail-${tag}`)).toEqual([]);
    expect(await ids(sup, `q=mail-${tag}&show_email=true`)).toEqual([target.id]);
    expect(await ids(platform, `q=mail-${tag}&show_email=true`)).toEqual([]);
    for (const h of [sup, platform]) {
      expect(await ids(h, `q=Name ${tag}x`)).toEqual([target.id]);
      expect(await ids(h, `q=${target.id}`)).toEqual([target.id]);
    }
  });

  it('returns addresses only with that same opt-in, and records who looked, never the words searched for (SDD §22.76)', async () => {
    const tag = crypto.randomUUID().slice(0, 8);
    const target = await createUser({ email: `shown-${tag}@school.edu` });
    const sup = await adminHeaders('super');
    const platform = await adminHeaders('platform');
    const get = async (h: Record<string, string>, extra: string) =>
      (await call('GET', `/admin/users?q=${target.id}${extra}`, { headers: h })).text();
    expect(await get(sup.h, '&show_email=true')).toContain(`shown-${tag}@school.edu`);
    for (const body of [await get(sup.h, ''), await get(platform.h, ''), await get(platform.h, '&show_email=true')]) {
      expect(body).toContain(target.id);
      expect(body).not.toContain(tag);
    }
    const { results } = await d1
      .prepare(`SELECT details_json FROM audit_events WHERE action = 'admin.user_list' AND actor_id = ? ORDER BY id`)
      .bind(sup.a.id)
      .all<{ details_json: string }>();
    expect(results.map((r) => JSON.parse(r.details_json) as unknown)).toEqual([
      { searched: true, emails_shown: true, results: 1 },
      { searched: true, emails_shown: false, results: 1 },
    ]);
  });

  it('granting the teacher role is audited and applies at once', async () => {
    const { a, h } = await adminHeaders();
    const u = await createUser();
    const res = await call('PATCH', `/admin/users/${u.id}`, {
      body: { expected_updated_at: await current(u.id), role: 'teacher' },
      headers: h,
    });
    expect(res.status).toBe(200);
    const body = await res.json<Record<string, unknown>>();
    expect(body).toMatchObject({ role: 'teacher' });
    expect(body).not.toHaveProperty('teacher_status');
    const audit = await (
      await call('GET', `/admin/audit?actor=${a.id}`, { headers: h })
    ).json<Page<{ action: string; actor_name: string | null; target_id: string }>>();
    expect(audit.results[0]).toMatchObject({
      action: 'admin.user_update',
      actor_name: `User ${a.id.slice(-4)}`,
      target_id: u.id,
    });
    // the new teacher can create courses right away (role re-read per request)
    expect((await call('POST', '/courses', { body: { title: 'x' }, headers: await bearer(u) })).status).toBe(201);
  });

  it('a ban takes effect immediately for access and refresh tokens, and the account gets no more pushes', async () => {
    const { h } = await adminHeaders();
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'native');
    await d1
      .prepare(
        `INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES ('banned-device-token-0001', ?, 'ios', 1, 1)`,
      )
      .bind(u.id)
      .run();
    expect(
      (await call('PATCH', `/admin/users/${u.id}`, { body: { expected_updated_at: await current(u.id), is_banned: true }, headers: h }))
        .status,
    ).toBe(200);
    expect((await call('GET', '/me', { headers: { Authorization: `Bearer ${s.accessToken}` }, browser: false })).status).toBe(401);
    expect((await call('POST', '/auth/refresh', { body: { refresh_token: s.refreshToken }, browser: false })).status).toBe(401);
    expect(await d1.prepare(`SELECT 1 FROM device_tokens WHERE user_id = ?`).bind(u.id).first()).toBeNull();
  });

  it('stale expected_updated_at is 409; self-modification and stale sign-in are refused', async () => {
    const { a, h } = await adminHeaders();
    const u = await createUser();
    await d1
      .prepare(
        `INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES ('kept-device-token-00001', ?, 'ios', 1, 1)`,
      )
      .bind(u.id)
      .run();
    expect(
      await errCode(await call('PATCH', `/admin/users/${u.id}`, { body: { expected_updated_at: 1, is_banned: true }, headers: h })),
    ).toBe('common.errConflict');
    // a refused ban changes nothing, devices included
    expect(await d1.prepare(`SELECT 1 FROM device_tokens WHERE user_id = ?`).bind(u.id).first()).not.toBeNull();
    expect(
      await errCode(
        await call('PATCH', `/admin/users/${a.id}`, { body: { expected_updated_at: await current(a.id), role: 'student' }, headers: h }),
      ),
    ).toBe('admin.errSelfModify');
    const old = await bearer(a, { authTime: nowSeconds() - 3600 });
    expect(
      await errCode(
        await call('PATCH', `/admin/users/${u.id}`, { body: { expected_updated_at: await current(u.id), is_banned: true }, headers: old }),
      ),
    ).toBe('auth.errRecentSignInRequired');
  });

  it('admins have no implicit course permissions', async () => {
    const { h } = await adminHeaders();
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    expect((await call('GET', `/courses/${cid}`, { headers: h })).status).toBe(404);
  });

  describe('school admins (docs/04-admin.md §2)', () => {
    async function schoolHeaders() {
      const schoolId = await createSchool();
      const a = await createUser({ role: 'admin', adminScope: 'school', schoolId });
      return { a, h: await bearer(a), schoolId };
    }

    it('reach overview, users, courses and their schools but not the audit log or platform settings', async () => {
      const { h } = await schoolHeaders();
      for (const path of ['/admin/overview', '/admin/users', '/admin/courses', '/admin/schools']) {
        expect((await call('GET', path, { headers: h })).status, path).toBe(200);
      }
      for (const path of ['/admin/audit', '/admin/settings/periods']) {
        expect((await call('GET', path, { headers: h })).status, path).toBe(403);
      }
    });

    it('can ban ordinary accounts, but not touch admins or grant admin roles', async () => {
      const { h, schoolId } = await schoolHeaders();
      const plain = await createUser({ schoolId });
      const ok = await call('PATCH', `/admin/users/${plain.id}`, {
        body: { expected_updated_at: await current(plain.id), is_banned: true },
        headers: h,
      });
      expect(ok.status).toBe(200);
      const owner = await createUser({ role: 'admin', schoolId });
      const peer = await createUser({ role: 'admin', adminScope: 'school', schoolId });
      for (const target of [owner, peer]) {
        expect(
          await errCode(
            await call('PATCH', `/admin/users/${target.id}`, {
              body: { expected_updated_at: await current(target.id), is_banned: true },
              headers: h,
            }),
          ),
        ).toBe('admin.errForbiddenTarget');
      }
      const student = await createUser({ schoolId });
      for (const body of [{ role: 'admin' }, { admin_scope: 'school' }, { school_id: null }]) {
        expect(
          await errCode(
            await call('PATCH', `/admin/users/${student.id}`, {
              body: { expected_updated_at: await current(student.id), ...body },
              headers: h,
            }),
          ),
        ).toBe('admin.errForbiddenTarget');
      }
    });

    it('platform admins can mint a school admin', async () => {
      const { h } = await adminHeaders();
      const u = await createUser();
      const res = await call('PATCH', `/admin/users/${u.id}`, {
        body: { expected_updated_at: await current(u.id), role: 'admin', admin_scope: 'school' },
        headers: h,
      });
      expect(res.status).toBe(200);
      expect(await res.json()).toMatchObject({ role: 'admin', admin_scope: 'school' });
    });
  });

  describe('overview and courses', () => {
    it('overview counts users and courses', async () => {
      const { h } = await adminHeaders();
      await createUser();
      const t = await createUser({ role: 'teacher' });
      await createCourse(t);
      const o = await (
        await call('GET', '/admin/overview', { headers: h })
      ).json<{
        users: { total: number; teacher: number; admin: number };
        courses: { active: number };
        last_7d: { new_users: number };
      }>();
      expect(o.users.total).toBeGreaterThanOrEqual(3);
      expect(o.users.admin).toBeGreaterThanOrEqual(1);
      expect(o).toHaveProperty('pending_teachers'); // SDD §22.33 (test/routes/teacherApplications.test.ts)
      expect(o.courses.active).toBeGreaterThanOrEqual(1);
      expect(o.last_7d.new_users).toBeGreaterThanOrEqual(3);
    });

    it('lists, searches, shows and archives courses without exposing the join code', async () => {
      const { a, h } = await adminHeaders();
      const t = await createUser({ role: 'teacher' });
      const tag = crypto.randomUUID().slice(0, 8);
      const cid = await createCourse(t, { title: `Algo ${tag}`, joinCode: 'ABCDEF' });
      const list = await (await call('GET', `/admin/courses?q=${tag}`, { headers: h })).json<Page<{ id: string; student_count: number }>>();
      expect(list.results.map((c) => c.id)).toEqual([cid]);
      const detail = await call('GET', `/admin/courses/${cid}`, { headers: h });
      expect(JSON.stringify(await detail.json())).not.toContain('ABCDEF');
      const arch = await call('PATCH', `/admin/courses/${cid}`, { body: { archived: true }, headers: h });
      expect(await arch.json()).toMatchObject({ id: cid, archived: true });
      expect((await (await call('GET', `/admin/courses?q=${tag}&archived=false`, { headers: h })).json<Page<unknown>>()).results).toEqual(
        [],
      );
      const log = await (
        await call('GET', `/admin/audit?course=${cid}`, { headers: h })
      ).json<Page<{ action: string; actor_id: string }>>();
      expect(log.results[0]).toMatchObject({ action: 'course.archive', actor_id: a.id });
      expect((await call('GET', '/admin/courses/00000000-0000-7000-8000-000000000000', { headers: h })).status).toBe(404);
    });
  });
});

describe('a bound school account (SDD §22.42)', () => {
  it('a platform admin moving the person ends the binding, so they pick again', async () => {
    const { h } = await adminHeaders('super');
    const [bound, other] = [await createSchool(), await createSchool()];
    await d1.prepare('UPDATE schools SET uniauth_id = ?, uniauth_active = 1 WHERE id = ?').bind(`ua-${bound}`, bound).run();
    const binding = async (id: string) =>
      (
        await d1
          .prepare('SELECT uniauth_school_id AS s FROM user_school_identities WHERE user_id = ?')
          .bind(id)
          .first<{ s: string | null }>()
      )?.s;
    const patch = async (id: string, school_id: string | null) =>
      (await call('PATCH', `/admin/users/${id}`, { headers: h, body: { school_id, expected_updated_at: await current(id) } })).status;
    for (const target of [other, null]) {
      const u = await createUser({ schoolId: bound });
      await d1.prepare('INSERT INTO user_school_identities (user_id, uniauth_school_id) VALUES (?, ?)').bind(u.id, `ua-${bound}`).run();
      expect(await patch(u.id, target)).toBe(200);
      expect(await binding(u.id)).toBeNull();
      expect((await call('PATCH', '/me', { headers: await bearer(u), body: { school_id: other } })).status).toBe(200);
    }
    // Put into the bound school: the school still decides.
    const u = await createUser({ schoolId: other });
    await d1.prepare('INSERT INTO user_school_identities (user_id, uniauth_school_id) VALUES (?, ?)').bind(u.id, `ua-${bound}`).run();
    expect(await patch(u.id, bound)).toBe(200);
    expect(await binding(u.id)).toBe(`ua-${bound}`);
  });
});
