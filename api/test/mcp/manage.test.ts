/** What an AI tool may change as an administrator (docs/11-mcp-server.md §4.5): role, school, second factor, undo. */
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import type { McpCallInput, McpScope } from '../../src/mcp/contract';
import type { AiChangeJson } from '../../src/mcp/changes';
import { mcpGateway } from '../../src/mcp/gateway';
import { signTicket } from '../../src/mcp/ticket';
import { MCP_ALL_SCOPES } from '../../src/mcp/contract';
import type { Env } from '../../src/env';
import { uuidv7 } from '../../src/lib/ids';
import { nowSeconds } from '../../src/lib/time';
import { recordSecondFactor } from '../../src/services/accounts/passkeys';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createCourse, createSchool, createUser, type TestUser } from '../helpers/fixtures';
import { d1 } from '../pg';

const MANAGE: McpScope[] = ['admin:manage'];

async function via(
  u: TestUser,
  input: Omit<McpCallInput, 'scopes'>,
  opts: { scopes?: readonly McpScope[]; at?: number; gid?: string; env?: Partial<Env> } = {},
) {
  const scopes = [...(opts.scopes ?? MANAGE)];
  const env = testEnv({ AUTH_BACKEND: 'uniauth', MCP_ENABLED: '1', ...opts.env });
  const at = opts.at ?? nowSeconds();
  const ua = { authTokenVersion: 0, authCheckedAt: Date.now() };
  const ticket = await signTicket(env, u.id, { gid: opts.gid ?? crypto.randomUUID(), scopes, tv: 0, at, st: at, ua }, nowSeconds() + 3600);
  const ctx = createExecutionContext();
  const r = await mcpGateway(env, ctx).call(ticket, { scopes, ...input });
  await waitOnExecutionContext(ctx);
  if (!r.ok) return { status: 0, code: r.code as string, body: {} as Record<string, unknown> };
  const body = (r.data.body ?? {}) as Record<string, unknown>;
  return { status: r.data.status, code: (body.error as { code?: string } | undefined)?.code, body };
}

const superAdmin = () => createUser({ role: 'admin', adminScope: 'super' });
const platformAdmin = () => createUser({ role: 'admin', adminScope: 'platform' });
/** Administers nothing through an AI tool: tools exist only with UniAuth, where admin_scope='school' is not read. */
const schoolAdmin = async (schoolId: string) => createUser({ role: 'admin', adminScope: 'school', schoolId });

const changes = async (u: TestUser) => {
  const res = await call('GET', '/ai-changes', { headers: await bearer(u) });
  return (await res.json<{ results: AiChangeJson[] }>()).results;
};
const undo = async (u: TestUser, id: string | undefined) => call('POST', `/ai-changes/${id}/undo`, { headers: await bearer(u) });
const row = <T>(sql: string, ...args: unknown[]) =>
  d1
    .prepare(sql)
    .bind(...args)
    .first<T>();
const account = (id: string) =>
  row<{ role: string; is_banned: boolean | number; updated_at: number; admin_scope: string }>(
    'SELECT role, is_banned, updated_at, admin_scope FROM users WHERE id = ?',
    id,
  );
const patchUser = async (admin: TestUser, id: string, change: Record<string, unknown>, opts: Parameters<typeof via>[2] = {}) => {
  const path = `/admin/users/${id}`;
  const u = await account(id);
  return via(admin, { method: 'PATCH', path, body: { expected_updated_at: Number(u?.updated_at), ...change } }, opts);
};

async function application(userId: string, schoolId: string | null) {
  const id = uuidv7();
  const t = Date.now();
  await d1
    .prepare(`INSERT INTO teacher_applications (id, user_id, school_id, status, created_at, updated_at) VALUES (?, ?, ?, 'pending', ?, ?)`)
    .bind(id, userId, schoolId, t, t)
    .run();
  return id;
}

describe('users', () => {
  it('an admin suspends an account, and takes it back; a school’s administrator may not', async () => {
    const school = await createSchool();
    const [admin, former, student] = await Promise.all([platformAdmin(), schoolAdmin(school), createUser({ schoolId: school })]);
    expect((await via(former, { method: 'GET', path: `/admin/users/${student.id}` })).status).not.toBe(200);
    expect((await patchUser(former, student.id, { is_banned: true })).status).not.toBe(200);
    const read = await via(admin, { method: 'GET', path: `/admin/users/${student.id}` });
    expect(read.body).toMatchObject({ id: student.id, email: null });

    expect((await patchUser(admin, student.id, { is_banned: true })).status).toBe(200);
    const [change] = await changes(admin);
    expect(change).toMatchObject({ target: 'admin_user', action: 'edit', can_undo: true });
    expect(change?.fields).toEqual([{ field: 'is_banned', before: false, after: true }]);
    expect((await undo(admin, change?.id)).status).toBe(204);
    expect(Boolean((await account(student.id))?.is_banned)).toBe(false);
  });

  it('never makes, unmakes or touches an administrator, with every scope there is', async () => {
    const school = await createSchool();
    const [admin, student, other, top] = await Promise.all([superAdmin(), createUser(), schoolAdmin(school), platformAdmin()]);
    const all = { scopes: MCP_ALL_SCOPES };
    for (const change of [
      { role: 'admin' },
      { role: 'teacher' },
      { admin_scope: 'platform' },
      { is_banned: false, admin_scope: 'school' },
      { nickname: 'x' },
    ])
      expect((await patchUser(admin, student.id, change, all)).code, JSON.stringify(change)).toBe('forbidden');
    for (const target of [other, top]) {
      expect((await patchUser(admin, target.id, { is_banned: true }, all)).code).toBe('admin.errForbiddenTarget');
      expect((await patchUser(admin, target.id, { role: 'student' }, all)).code).toBe('forbidden');
    }
    expect((await patchUser(admin, admin.id, { is_active: false })).code).toBe('admin.errSelfModify');
    expect(await account(student.id)).toMatchObject({ role: 'student' });
    // By hand, the super admin still can.
    const u = await account(other.id);
    const res = await call('PATCH', `/admin/users/${other.id}`, {
      headers: await bearer(admin),
      body: { expected_updated_at: Number(u?.updated_at), is_active: false },
    });
    expect(res.status).toBe(200);
  });

  it('needs the scope, an administrator, a recent sign-in and the second factor', async () => {
    const [admin, teacher, student] = await Promise.all([superAdmin(), createUser({ role: 'teacher' }), createUser()]);
    const change = { is_banned: true };
    expect((await patchUser(admin, student.id, change, { scopes: ['admin:read', 'admin:people'] })).code).toBe('forbidden');
    expect((await patchUser(teacher, student.id, change)).status).toBe(403);
    expect((await patchUser(admin, student.id, change, { at: nowSeconds() - 16 * 60 })).code).toBe('auth.errRecentSignInRequired');

    const gid = uuidv7();
    const env = { ADMIN_PASSKEY_REQUIRED: '1' };
    expect((await patchUser(admin, student.id, change, { gid, env })).code).toBe('auth.errSecondFactorRequired');
    await recordSecondFactor(testEnv(), { userId: admin.id, familyId: gid }, { at: Date.now(), method: 'sign_in' });
    expect((await patchUser(admin, student.id, change, { gid, env })).status).toBe(200);
  });
});

describe('teacher applications', () => {
  it('are decided by the school they name, recorded, and cannot be taken back', async () => {
    const home = await createSchool();
    const [admin, stranger, applicant] = await Promise.all([platformAdmin(), schoolAdmin(home), createUser({ schoolId: home })]);
    const id = await application(applicant.id, home);
    const path = `/admin/teacher-applications/${id}`;
    expect((await via(stranger, { method: 'GET', path })).status).not.toBe(200);
    expect((await via(stranger, { method: 'POST', path: `${path}/approve` })).status).not.toBe(200);
    expect((await via(admin, { method: 'POST', path: `${path}/approve` })).status).toBe(200);
    expect(await account(applicant.id)).toMatchObject({ role: 'teacher' });
    const [change] = await changes(admin);
    expect(change).toMatchObject({ target: 'admin_teacher', can_undo: false });
    expect(change?.fields).toEqual([{ field: 'status', before: 'pending', after: 'approved' }]);
    expect(JSON.stringify(change)).not.toContain(applicant.email);
  });
});

describe('courses, schools, periods and the notice', () => {
  it('archiving is recorded without addresses and taken back', async () => {
    const school = await createSchool();
    const [admin, teacher] = await Promise.all([platformAdmin(), createUser({ role: 'teacher', schoolId: school })]);
    const cid = await createCourse(teacher);
    const stranger = await schoolAdmin(school);
    const patch = { method: 'PATCH' as const, path: `/admin/courses/${cid}`, body: { archived: true } };
    expect((await via(stranger, patch)).status).not.toBe(200);
    expect((await via(admin, patch)).status).toBe(200);
    const [change] = await changes(admin);
    expect(change?.fields).toEqual([{ field: 'archived', before: false, after: true }]);
    expect(JSON.stringify(change)).not.toContain(teacher.email);
    expect((await undo(admin, change?.id)).status).toBe(204);
    expect((await row<{ archived_at: number | null }>('SELECT archived_at FROM courses WHERE id = ?', cid))?.archived_at).toBeNull();
  });

  it('a school is added, renamed and put back, and one with sign-in settings stays', async () => {
    const [admin, school] = await Promise.all([superAdmin(), createSchool()]);
    const name = `New ${uuidv7()}`;
    const made = await via(admin, { method: 'POST', path: '/admin/schools', body: { name } });
    expect(made.status).toBe(201);
    const path = `/admin/schools/${String(made.body.id)}`;
    expect((await via(admin, { method: 'PATCH', path, body: { name: `${name} 2` } })).status).toBe(200);
    const [edit, create] = await changes(admin);
    expect((await undo(admin, edit?.id)).status).toBe(204);
    expect((await undo(admin, create?.id)).status).toBe(204);
    expect(await row('SELECT id FROM schools WHERE id = ?', made.body.id)).toBeNull();

    await d1
      .prepare(`INSERT INTO school_roster_sources (school_id, url, term, updated_at) VALUES (?, 'https://sis.example.edu', '115-1', ?)`)
      .bind(school, Date.now())
      .run();
    const del = { method: 'DELETE' as const, path: `/admin/schools/${school}` };
    expect((await via(admin, del)).code).toBe('admin.errSchoolInUse');
    expect(await row('SELECT id FROM schools WHERE id = ?', school)).not.toBeNull();
    expect((await via(await platformAdmin(), { method: 'DELETE', path: `/admin/schools/${await createSchool()}` })).status).toBe(204);
  });

  it('a period table goes back to its own or to none', async () => {
    const school = await createSchool();
    const admin = await platformAdmin();
    const path = `/admin/schools/${school}/periods`;
    const own = async () => (await via(admin, { method: 'GET', path })).body.own;
    const periods = [{ label: '1', start_time: '08:00', end_time: '09:00' }];
    expect((await via(admin, { method: 'PUT', path, body: { periods } })).status).toBe(200);
    // Inherited before: taking it back removes the table.
    const [first] = await changes(admin);
    expect((await undo(admin, first?.id)).status).toBe(204);
    expect(await own()).toBe(false);

    await via(admin, { method: 'PUT', path, body: { periods } });
    expect((await via(admin, { method: 'DELETE', path })).status).toBe(200);
    const [removed] = await changes(admin);
    expect((await undo(admin, removed?.id)).status).toBe(204);
    expect(await own()).toBe(true);
    const stranger = await schoolAdmin(school);
    expect((await via(stranger, { method: 'PUT', path, body: { periods } })).status).not.toBe(200);
  });

  it('a first site notice can be withdrawn from the log, a replaced one cannot', async () => {
    await d1.prepare(`DELETE FROM platform_settings WHERE key = 'site.notice'`).run();
    const admin = await superAdmin();
    const put = (message_zh: string) => via(admin, { method: 'PUT', path: '/admin/site-notice', body: { level: 'info', message_zh } });
    expect((await put('一')).status).toBe(200);
    expect((await put('二')).status).toBe(200);
    const [second, first] = await changes(admin);
    expect(second).toMatchObject({ target: 'admin_notice', title: '二', can_undo: false });
    expect(first).toMatchObject({ title: '一', can_undo: true });
    expect(await errCode(await undo(admin, first?.id))).toBe('aiChanges.errChangedSince');
    expect((await via(admin, { method: 'DELETE', path: '/admin/site-notice' })).status).toBe(204);
    expect((await put('三')).status).toBe(200);
    const [third] = await changes(admin);
    expect((await undo(admin, third?.id)).status).toBe(204);
    expect(await row(`SELECT key FROM platform_settings WHERE key = 'site.notice'`)).toBeNull();
  });
});

it('its reads answer by rank: reports and the notice for the platform, the default table for the super administrator', async () => {
  const school = await createSchool();
  const admins = [await superAdmin(), await platformAdmin(), await schoolAdmin(school)];
  const got = async (path: string) => Promise.all(admins.map(async (a) => (await via(a, { method: 'GET', path })).status));
  expect(await got('/admin/settings/periods')).toEqual([200, 403, 403]);
  expect(await got('/admin/reports')).toEqual([200, 200, 403]);
  expect(await got('/admin/site-notice')).toEqual([200, 200, 403]);
  expect((await got('/admin/schools')).map((s) => s === 200)).toEqual([true, true, false]);
  expect((await got(`/admin/schools/${school}/periods`)).map((s) => s === 200)).toEqual([true, true, false]);
});

describe('what has no way back is recorded without one', () => {
  it('a new teacher for an orphaned course, keeping the address out of the log', async () => {
    const [admin, gone, next] = await Promise.all([superAdmin(), createUser({ role: 'teacher' }), createUser({ role: 'teacher' })]);
    const cid = await createCourse(gone);
    await d1.prepare('UPDATE courses SET owner_deleted_at = ? WHERE id = ?').bind(Date.now(), cid).run();
    const res = await via(admin, { method: 'POST', path: `/admin/courses/${cid}/teacher`, body: { email: next.email } });
    expect(res.status).toBe(200);
    const [change] = await changes(admin);
    expect(change).toMatchObject({ target: 'admin_course', target_id: cid, can_undo: false });
    const stored = await row('SELECT * FROM ai_changes WHERE actor_id = ?', admin.id);
    expect(JSON.stringify(stored)).not.toContain(next.email);
  });

  it('a rejected application', async () => {
    const [admin, applicant] = await Promise.all([superAdmin(), createUser()]);
    const path = `/admin/teacher-applications/${await application(applicant.id, null)}/reject`;
    expect((await via(admin, { method: 'POST', path, body: { reason: 'Which department?' } })).status).toBe(200);
    const [change] = await changes(admin);
    expect(change).toMatchObject({ target: 'admin_teacher', can_undo: false });
    expect(change?.fields).toContainEqual({ field: 'status', before: 'pending', after: 'rejected' });
  });

  it('resolved reports, all on the same content, and a share link turned off', async () => {
    const [admin, owner, one, two] = await Promise.all([superAdmin(), createUser(), createUser(), createUser()]);
    const set = uuidv7();
    const t = Date.now();
    await d1
      .prepare(
        `INSERT INTO question_sets (id, owner_id, title, items_json, item_count, bytes, share_token, created_at, updated_at) VALUES (?, ?, 'Set', '[]', 0, 2, ?, ?, ?)`,
      )
      .bind(set, owner.id, uuidv7(), t, t)
      .run();
    const report = async (reporter: TestUser) => {
      const id = uuidv7();
      await d1
        .prepare(
          `INSERT INTO content_reports (id, kind, target_id, owner_id, reporter_id, reason, status, created_at) VALUES (?, 'question_set', ?, ?, ?, 'spam', 'open', ?)`,
        )
        .bind(id, set, owner.id, reporter.id, Date.now())
        .run();
      return id;
    };
    const [first, second] = [await report(one), await report(two)];
    expect((await via(admin, { method: 'DELETE', path: `/admin/reports/${first}/share` })).status).toBe(204);
    expect((await via(admin, { method: 'POST', path: `/admin/reports/${first}/resolve` })).status).toBe(204);
    expect((await row<{ status: string }>('SELECT status FROM content_reports WHERE id = ?', second))?.status).toBe('resolved');
    const list = await changes(admin);
    expect(list.map((c) => [c.target, c.can_undo])).toEqual([
      ['admin_report', false],
      ['admin_report', false],
    ]);
  });
});

describe('put back', () => {
  it('the school a platform admin moved somebody to', async () => {
    const [admin, student, school] = await Promise.all([platformAdmin(), createUser(), createSchool()]);
    expect((await patchUser(admin, student.id, { school_id: school })).status).toBe(200);
    const [change] = await changes(admin);
    expect((await undo(admin, change?.id)).status).toBe(204);
    expect((await row<{ school_id: string | null }>('SELECT school_id FROM users WHERE id = ?', student.id))?.school_id).toBeNull();
  });

  it('the default period table of a super administrator', async () => {
    await d1.prepare(`DELETE FROM platform_settings WHERE key = 'school.periods'`).run();
    const admin = await superAdmin();
    const periods = Array.from({ length: 20 }, (_, i) => {
      const h = String(i).padStart(2, '0');
      return { label: String(i + 1), start_time: `${h}:00`, end_time: `${h}:50` };
    });
    const path = '/admin/settings/periods';
    expect((await via(admin, { method: 'PUT', path, body: { periods } })).status).toBe(200);
    const [change] = await changes(admin);
    expect((await undo(admin, change?.id)).status).toBe(204);
    expect((await via(admin, { method: 'GET', path })).body.own).toBe(false);
  });
});
