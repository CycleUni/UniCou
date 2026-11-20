import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { nowSeconds } from '../../src/lib/time';
import { issueSession } from '../../src/services/accounts/sessions';
import { call, errCode, fakeEmailQueue, testEnv } from '../helpers/app';
import { bearer, createCourse, createUser } from '../helpers/fixtures';

type AdminUser = { id: string; role: string; teacher_status: string; is_banned: boolean; updated_at: number };
type Page<T> = { results: T[]; next_cursor: string | null };

async function adminHeaders() {
  const a = await createUser({ role: 'admin' });
  return { a, h: await bearer(a) };
}
async function current(id: string) {
  return (await env.DB.prepare(`SELECT updated_at FROM users WHERE id = ?`).bind(id).first<{ updated_at: number }>())?.updated_at ?? 0;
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
    const { h } = await adminHeaders();
    const tag = crypto.randomUUID().slice(0, 8);
    for (let i = 0; i < 3; i++) await createUser({ email: `pending-${tag}-${i}@school.edu`, teacherStatus: 'pending' });
    const p1 = await (await call('GET', `/admin/users?q=${tag}&teacher_status=pending&limit=2`, { headers: h })).json<Page<AdminUser>>();
    expect(p1.results).toHaveLength(2);
    const p2 = await (
      await call('GET', `/admin/users?q=${tag}&teacher_status=pending&limit=2&cursor=${p1.next_cursor ?? ''}`, { headers: h })
    ).json<Page<AdminUser>>();
    expect(p2.results).toHaveLength(1);
    expect(new Set([...p1.results, ...p2.results].map((u) => u.id)).size).toBe(3);
    // LIKE wildcards in q are literal
    expect((await (await call('GET', `/admin/users?q=%25`, { headers: h })).json<Page<AdminUser>>()).results).toEqual([]);
  });

  it('approving a teacher grants the role, mails them, and is audited (A-07)', async () => {
    const { a, h } = await adminHeaders();
    const u = await createUser({ teacherStatus: 'pending' });
    const q = fakeEmailQueue();
    const res = await call('PATCH', `/admin/users/${u.id}`, {
      body: { expected_updated_at: await current(u.id), teacher_status: 'approved' },
      headers: h,
      env: testEnv({ EMAIL_QUEUE: q.queue }),
    });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ role: 'teacher', teacher_status: 'approved' });
    expect(q.sent).toEqual([expect.objectContaining({ template: 'teacher_approved', to_user_id: u.id })]);
    const audit = await (
      await call('GET', `/admin/audit?actor=${a.id}`, { headers: h })
    ).json<Page<{ action: string; target_id: string }>>();
    expect(audit.results[0]).toMatchObject({ action: 'admin.user_update', target_id: u.id });
    // the new teacher can create courses right away (role re-read per request)
    expect((await call('POST', '/courses', { body: { title: 'x' }, headers: await bearer(u) })).status).toBe(201);
  });

  it('a ban takes effect immediately for access and refresh tokens', async () => {
    const { h } = await adminHeaders();
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'native');
    expect(
      (await call('PATCH', `/admin/users/${u.id}`, { body: { expected_updated_at: await current(u.id), is_banned: true }, headers: h }))
        .status,
    ).toBe(200);
    expect((await call('GET', '/me', { headers: { Authorization: `Bearer ${s.accessToken}` }, browser: false })).status).toBe(401);
    expect((await call('POST', '/auth/refresh', { body: { refresh_token: s.refreshToken }, browser: false })).status).toBe(401);
  });

  it('stale expected_updated_at is 409; self-modification and stale sign-in are refused', async () => {
    const { a, h } = await adminHeaders();
    const u = await createUser();
    expect(
      await errCode(await call('PATCH', `/admin/users/${u.id}`, { body: { expected_updated_at: 1, is_banned: true }, headers: h })),
    ).toBe('common.errConflict');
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
});
