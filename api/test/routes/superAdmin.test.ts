import { d1 } from '../pg';
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { bearer, createSchool, createUser } from '../helpers/fixtures';

const updatedAt = async (id: string) =>
  (await d1.prepare(`SELECT updated_at FROM users WHERE id = ?`).bind(id).first<{ updated_at: number }>())?.updated_at ?? 0;
const patch = async (h: Record<string, string>, id: string, body: Record<string, unknown>) =>
  call('PATCH', `/admin/users/${id}`, { body: { expected_updated_at: await updatedAt(id), ...body }, headers: h });
const scopeOf = async (id: string) =>
  (await d1.prepare(`SELECT role, admin_scope FROM users WHERE id = ?`).bind(id).first<{ role: string; admin_scope: string }>()) ?? null;

describe('super admin tier (docs/04-admin.md §2)', () => {
  it('a super admin makes and unmakes platform and super admins', async () => {
    const s = await bearer(await createUser({ role: 'admin', adminScope: 'super' }));
    const u = await createUser();
    expect((await patch(s, u.id, { role: 'admin', admin_scope: 'platform' })).status).toBe(200);
    expect(await scopeOf(u.id)).toEqual({ role: 'admin', admin_scope: 'platform' });
    expect((await patch(s, u.id, { admin_scope: 'super' })).status).toBe(200);
    expect((await patch(s, u.id, { role: 'teacher' })).status).toBe(200);
  });

  it('a platform admin cannot grant platform or super, with or without a scope, nor touch one', async () => {
    const p = await bearer(await createUser({ role: 'admin', adminScope: 'platform' }));
    const u = await createUser();
    for (const body of [{ role: 'admin' }, { role: 'admin', admin_scope: 'platform' }, { role: 'admin', admin_scope: 'super' }]) {
      expect(await errCode(await patch(p, u.id, body))).toBe('admin.errForbiddenTarget');
    }
    expect((await scopeOf(u.id))?.role).toBe('student');
    for (const scope of ['platform', 'super'] as const) {
      const other = await createUser({ role: 'admin', adminScope: scope });
      expect(await errCode(await patch(p, other.id, { is_banned: true }))).toBe('admin.errForbiddenTarget');
      expect(await errCode(await patch(p, other.id, { role: 'student' }))).toBe('admin.errForbiddenTarget');
    }
  });

  it('a platform admin still makes and manages school admins', async () => {
    const p = await bearer(await createUser({ role: 'admin', adminScope: 'platform' }));
    const school = await createSchool();
    const u = await createUser();
    expect((await patch(p, u.id, { role: 'admin', admin_scope: 'school', school_id: school })).status).toBe(200);
    expect((await patch(p, u.id, { is_banned: true })).status).toBe(200);
  });

  it('a school admin still cannot touch admins at all', async () => {
    const school = await createSchool();
    const sa = await bearer(await createUser({ role: 'admin', adminScope: 'school', schoolId: school }));
    const u = await createUser({ schoolId: school });
    expect(await errCode(await patch(sa, u.id, { role: 'admin', admin_scope: 'school' }))).toBe('admin.errForbiddenTarget');
  });

  it('the platform default class-period table is the super admin’s alone; every platform admin reads it', async () => {
    const s = await bearer(await createUser({ role: 'admin', adminScope: 'super' }));
    const p = await bearer(await createUser({ role: 'admin', adminScope: 'platform' }));
    expect((await call('GET', '/admin/settings/periods', { headers: p })).status).toBe(403);
    expect((await call('GET', '/admin/settings/periods', { headers: s })).status).toBe(200);
    expect((await call('DELETE', '/admin/settings/periods', { headers: p })).status).toBe(403);
  });

  it('platform admins reach every school and the audit log, like before', async () => {
    const p = await bearer(await createUser({ role: 'admin', adminScope: 'platform' }));
    const s = await bearer(await createUser({ role: 'admin', adminScope: 'super' }));
    for (const h of [p, s]) {
      expect((await call('GET', '/admin/audit', { headers: h })).status).toBe(200);
      expect((await call('GET', '/admin/overview', { headers: h })).status).toBe(200);
    }
  });
});
