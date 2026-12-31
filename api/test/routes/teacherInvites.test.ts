/** SDD §22.114: teacher invitation links. A link fills in the application and marks it; it never grants the role. */
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createSchool, createUser } from '../helpers/fixtures';
import { linkedSchool, staffDirectory, uniauthIdOf } from '../helpers/staff';
import { d1 } from '../pg';

interface Made {
  id: string;
  token: string;
  expires_at: number;
}
interface Listed {
  results: { id: string; used: number; active: boolean; ended_at: number | null; created_by: { id: string } | null }[];
}

const platformAdmin = () => createUser({ role: 'admin' });

async function makeLink(schoolId: string, headers?: Record<string, string>): Promise<Made> {
  const res = await call('POST', `/admin/schools/${schoolId}/teacher-invites`, {
    headers: headers ?? (await bearer(await platformAdmin())),
  });
  expect(res.status, await res.clone().text()).toBe(201);
  return res.json<Made>();
}

const open = (headers: Record<string, string>, token: string, env = testEnv()) =>
  call('POST', '/me/teacher-invite/open', { headers, env, body: { token } });

const apply = (headers: Record<string, string>, school_id: string | null, invite: string) =>
  call('POST', '/me/teacher-application', { headers, body: { school_id, invite } });

const roleOf = async (id: string) => (await d1.prepare('SELECT role FROM users WHERE id = ?').bind(id).first<{ role: string }>())?.role;

const audits = async (action: string, target: string) =>
  (
    await d1
      .prepare('SELECT COUNT(*)::int AS n FROM audit_events WHERE action = ? AND target_id = ?')
      .bind(action, target)
      .first<{ n: number }>()
  )?.n;

describe('the link', () => {
  it('keeps only a hash, lasts TEACHER_INVITE_TTL, is audited and counts who used it', async () => {
    const school = await createSchool('邀請大學');
    const admin = await platformAdmin();
    const h = await bearer(admin);
    const before = Date.now();
    const link = await makeLink(school, h);
    expect(link.token).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(link.expires_at - before).toBeGreaterThanOrEqual(POLICY.TEACHER_INVITE_TTL);
    const row = await d1.prepare('SELECT token_hash FROM teacher_invites WHERE id = ?').bind(link.id).first<{ token_hash: string }>();
    expect(row?.token_hash).not.toContain(link.token);
    expect(await audits('teacher_invite.create', link.id)).toBe(1);

    for (let i = 0; i < 2; i++) {
      const u = await createUser();
      const uh = await bearer(u);
      const opened = await open(uh, link.token);
      expect(await opened.json()).toEqual({ school: { id: school, name: '邀請大學' }, expires_at: link.expires_at });
      expect((await apply(uh, school, link.token)).status).toBe(201);
    }
    const listed = await (await call('GET', `/admin/schools/${school}/teacher-invites`, { headers: h })).json<Listed>();
    expect(listed.results).toMatchObject([{ id: link.id, used: 2, active: true, created_by: { id: admin.id } }]);
    expect(JSON.stringify(listed)).not.toContain(link.token);
  });

  it('never grants the role, even with self-service teachers; the school approves with the invitation shown', async () => {
    const school = await createSchool();
    const admin = await platformAdmin();
    const h = await bearer(admin);
    const link = await makeLink(school, h);
    const u = await createUser();
    const uh = await bearer(u);
    const res = await call('POST', '/me/teacher-application', {
      headers: uh,
      env: testEnv({ TEACHER_REVIEW: '0' }),
      body: { school_id: school, invite: link.token },
    });
    expect(res.status).toBe(201);
    expect(await res.json()).toMatchObject({ status: 'pending' });
    expect(await roleOf(u.id)).toBe('student');

    // An application sent without a link is not in the invited list.
    const other = await createUser();
    await call('POST', '/me/teacher-application', { headers: await bearer(other), body: { school_id: school } });
    const list = await (
      await call('GET', `/admin/teacher-applications?school_id=${school}&invited=true`, { headers: h })
    ).json<{ results: { id: string; invite: unknown; user: { id: string } }[] }>();
    expect(list.results).toMatchObject([{ user: { id: u.id }, invite: { id: link.id, created_by: { id: admin.id } } }]);
    const all = await (await call('GET', `/admin/teacher-applications?school_id=${school}`, { headers: h })).json<{ results: unknown[] }>();
    expect(all.results).toHaveLength(2);

    const approved = await call('POST', `/admin/teacher-applications/${list.results[0]?.id ?? ''}/approve`, { headers: h });
    expect(approved.status).toBe(200);
    expect(await roleOf(u.id)).toBe('teacher');
  });

  it('answers unknown, ended and expired alike, for opening and for applying', async () => {
    const school = await createSchool();
    const h = await bearer(await platformAdmin());
    const ended = await makeLink(school, h);
    const expired = await makeLink(school, h);
    expect((await call('DELETE', `/admin/schools/${school}/teacher-invites/${ended.id}`, { headers: h })).status).toBe(204);
    expect(await audits('teacher_invite.end', ended.id)).toBe(1);
    // Ending it again finds nothing.
    expect((await call('DELETE', `/admin/schools/${school}/teacher-invites/${ended.id}`, { headers: h })).status).toBe(404);
    await d1
      .prepare('UPDATE teacher_invites SET expires_at = ? WHERE id = ?')
      .bind(Date.now() - 1, expired.id)
      .run();
    const u = await createUser();
    const uh = await bearer(u);
    for (const token of [ended.token, expired.token, 'x'.repeat(43), 'short']) {
      for (const res of [await open(uh, token), await apply(uh, school, token)]) {
        expect(res.status).toBe(404);
        expect(await errCode(res)).toBe('users.errTeacherInviteInvalid');
      }
    }
    expect(await roleOf(u.id)).toBe('student');
  });

  it("is for the invitation's school only, and for students", async () => {
    const school = await createSchool();
    const link = await makeLink(school);
    const uh = await bearer(await createUser());
    for (const other of [await createSchool(), null]) expect((await apply(uh, other, link.token)).status).toBe(400);
    const teacher = await open(await bearer(await createUser({ role: 'teacher' })), link.token);
    expect(await errCode(teacher)).toBe('users.errAlreadyTeacher');
    for (const role of ['ta', 'admin'] as const)
      expect((await open(await bearer(await createUser({ role })), link.token)).status).toBe(403);
  });

  it('refuses an account its school sign-in binds to another school', async () => {
    const [home, other] = [await linkedSchool(), await linkedSchool()];
    const link = await makeLink(other);
    const u = await createUser();
    await d1.prepare('INSERT INTO user_school_identities (user_id, uniauth_school_id) VALUES (?, ?)').bind(u.id, uniauthIdOf(home)).run();
    const uh = await bearer(u);
    for (const res of [await open(uh, link.token), await apply(uh, other, link.token)]) {
      expect(res.status).toBe(409);
      expect(await errCode(res)).toBe('users.errTeacherInviteOtherSchool');
    }
    // Their own school's link is fine.
    expect((await open(uh, (await makeLink(home)).token)).status).toBe(200);
  });

  it('a school has a limited number of working links', async () => {
    const school = await createSchool();
    const h = await bearer(await platformAdmin());
    const now = Date.now();
    for (let i = 0; i < POLICY.TEACHER_INVITE_MAX; i++)
      await d1
        .prepare('INSERT INTO teacher_invites (id, school_id, token_hash, created_at, expires_at) VALUES (?, ?, ?, ?, ?)')
        .bind(crypto.randomUUID(), school, crypto.randomUUID(), now, now + 60_000)
        .run();
    const res = await call('POST', `/admin/schools/${school}/teacher-invites`, { headers: h });
    expect(res.status).toBe(409);
    expect(await res.json()).toMatchObject({ error: { code: 'common.errLimitReached', max: POLICY.TEACHER_INVITE_MAX } });
    const unknown = await call('POST', `/admin/schools/${crypto.randomUUID()}/teacher-invites`, { headers: h });
    expect(unknown.status).toBe(404);
  });
});

describe("a school's administrator", () => {
  it('makes, sees and ends the links of their own school only; an existing teacher does none of it', async () => {
    const [mine, theirs] = [await linkedSchool(), await linkedSchool()];
    const dir = staffDirectory();
    const staff = await createUser({ role: 'teacher' });
    dir.grant(staff, mine, 'school_academic');
    const it_ = await createUser();
    dir.grant(it_, mine, 'school_it');
    const h = await bearer(staff);
    const elsewhere = await makeLink(theirs);
    const as = (method: string, path: string, headers = h) => call(method, path, { headers, env: dir.env });

    const made = await as('POST', `/admin/schools/${mine}/teacher-invites`);
    expect(made.status, await made.clone().text()).toBe(201);
    const { id } = await made.json<Made>();
    expect((await (await as('GET', `/admin/schools/${mine}/teacher-invites`)).json<Listed>()).results.map((r) => r.id)).toEqual([id]);
    for (const [method, path] of [
      ['GET', `/admin/schools/${theirs}/teacher-invites`],
      ['POST', `/admin/schools/${theirs}/teacher-invites`],
      ['DELETE', `/admin/schools/${theirs}/teacher-invites/${elsewhere.id}`],
    ] as const)
      expect((await as(method, path)).status).toBe(403);
    // Their own school's path does not reach another school's link.
    expect((await as('DELETE', `/admin/schools/${mine}/teacher-invites/${elsewhere.id}`)).status).toBe(404);
    // Without the job that decides on teachers, and a teacher with no job at all.
    for (const who of [it_, await createUser({ role: 'teacher' })])
      expect((await as('POST', `/admin/schools/${mine}/teacher-invites`, await bearer(who))).status).toBe(403);
    expect((await as('DELETE', `/admin/schools/${mine}/teacher-invites/${id}`)).status).toBe(204);
  });
});
