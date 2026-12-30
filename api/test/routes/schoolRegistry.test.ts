import { d1 } from '../pg';
/**
 * SDD §22.42 (AUTH_BACKEND=uniauth): the shared school registry, the school applied at sign-in, who becomes a teacher
 * without a reviewer, and the school sign-in going through CycleUni.
 */
import { describe, expect, it, vi } from 'vitest';
import { setQueryProbe } from '../../src/db';
import type { UniAuthRpc, UniAuthSchool, UniAuthUser } from '../../src/lib/uniauth';
import { bumpVersions } from '../../src/lib/cache';
import { POLICY } from '../../src/lib/policy';
import { handleUniAuthEvents } from '../../src/queues/uniauthEvents';
import { syncSchoolRegistry } from '../../src/services/schools/registry';
import { isStaffAffiliation, isSchoolEmail } from '../../src/services/schools/staffRules';
import type { SchoolRow } from '../../src/services/schools/registry';
import { call, cookieValue, errCode, fakeQueue, setCookies, testEnv } from '../helpers/app';
import { bearer, createSchool, createUser, type TestUser } from '../helpers/fixtures';
import type { Env } from '../../src/env';

const ok = <T>(data: T) => Promise.resolve({ ok: true as const, data });

let seq = 0;
/** A registry school with its own domain, so tests do not meet each other's rows. */
function record(over: Partial<UniAuthSchool> = {}): UniAuthSchool {
  const n = ++seq;
  return {
    id: `TW-S${n}`,
    name: `School ${n}`,
    translations: { 'zh-TW': { name: `測試大學${n}` } },
    emailDomain: `s${n}.edu.tw`,
    emailDomains: [],
    studentEmailDomain: '',
    isActive: true,
    ...over,
  };
}

/** A school whose students have their own subdomain. */
function split(over: Partial<UniAuthSchool> = {}): UniAuthSchool {
  const r = record();
  return { ...r, studentEmailDomain: `stu.${r.emailDomain}`, emailDomains: [`stu.${r.emailDomain}`], ...over };
}

type Stub = Partial<Record<keyof UniAuthRpc, unknown>>;

function uniauth(schools: UniAuthSchool[], over: Stub = {}, version = 1) {
  const rpc: Stub = {
    listSchools: vi.fn(() => ok({ version, schools })),
    getSchool: vi.fn(({ id }: { id: string }) => ok(schools.find((s) => s.id === id) ?? null)),
    matchSchoolByEmail: vi.fn(({ email }: { email: string }) =>
      ok(schools.find((s) => email.endsWith(`@${s.emailDomain}`) || email.endsWith(`.${s.emailDomain}`)) ?? null),
    ),
    listSsoSchools: vi.fn(() => ok(schools.map((s) => ({ id: s.id, buttonLabel: null })))),
    ...over,
  };
  const push = fakeQueue();
  const e = testEnv({
    AUTH_BACKEND: 'uniauth',
    ACCOUNT_CENTER_URL: 'https://cycleuni.test/account/',
    UNICOU_AUTH: rpc as unknown as UniAuthRpc,
    UNICOU_PUSH_QUEUE: push.queue,
    FCM_SERVICE_ACCOUNT: '{}',
  });
  return { env: e, rpc, push };
}

const schoolRow = (uniauthId: string) => d1.prepare('SELECT * FROM schools WHERE uniauth_id = ?').bind(uniauthId).first();
const localId = async (uniauthId: string) => (await schoolRow(uniauthId))?.id as string;
const userRow = (id: string) =>
  d1
    .prepare('SELECT role, school_id, default_student_no FROM users WHERE id = ?')
    .bind(id)
    .first<{ role: string; school_id: string | null; default_student_no: string | null }>();
const identity = (id: string) => d1.prepare('SELECT * FROM user_school_identities WHERE user_id = ?').bind(id).first();

const au = (u: { id: string; email: string }, over: Partial<UniAuthUser> = {}): UniAuthUser => ({
  id: u.id,
  email: u.email,
  emailVerified: true,
  username: null,
  displayName: 'Ua Person',
  givenName: null,
  familyName: null,
  avatarUrl: null,
  locale: 'zh-TW',
  tokenVersion: 3,
  profileVersion: 1,
  hasPassword: false,
  passkeyRequired: false,
  ...over,
});

/** Sign in with a code from CycleUni, as after its school sign-in when [claims] are given. */
async function exchange(user: TestUser, schools: UniAuthSchool[], sso?: { school: string; affiliation?: string; studentNo?: string }) {
  const ctx = {
    authTime: Date.now(),
    amr: [sso ? 'sso' : 'pwd'],
    ...(sso
      ? {
          schoolId: sso.school,
          schoolClaims: {
            ...(sso.affiliation === undefined ? {} : { affiliation: sso.affiliation }),
            ...(sso.studentNo === undefined ? {} : { studentNo: sso.studentNo }),
          },
        }
      : {}),
  };
  const u = uniauth(schools, { exchangeCode: () => ok({ user: au(user), ctx, consentsRequired: [] }) });
  const res = await call('POST', '/auth/uniauth/exchange', {
    body: { code: 'c'.repeat(32), code_verifier: 'v'.repeat(43), redirect_uri: 'https://app.test/cb', client: 'native' },
    env: u.env,
  });
  expect(res.status, await res.clone().text()).toBe(200);
  return { ...u, body: await res.json<{ user: { role: string }; access_token: string }>() };
}

const platformAdmin = async () => bearer(await createUser({ role: 'admin' }));

describe('registry sync', () => {
  it('creates schools, links one that already exists by name without touching what UniCou added, and repeats harmlessly', async () => {
    const mine = await createSchool('臺灣示範大學', [{ label: '1', start_time: '08:00', end_time: '08:50' }]);
    const a = record({ name: 'Demo University', translations: { 'zh-TW': { name: '台灣示範大學' } } });
    const b = record();
    const u = uniauth([a, b]);
    expect(await syncSchoolRegistry(u.env, { full: true })).toMatchObject({ created: 1, linked: 1, updated: 0 });
    expect(await localId(a.id)).toBe(mine);
    const row = await schoolRow(a.id);
    expect(row).toMatchObject({ name: '台灣示範大學', uniauth_active: 1 });
    expect(row?.periods_json).toContain('08:00');
    expect(await syncSchoolRegistry(u.env, { full: true })).toMatchObject({ created: 0, linked: 0, updated: 2 });

    await d1.prepare('UPDATE schools SET staff_affiliations_json = \'["x"]\' WHERE id = ?').bind(mine).run();
    await syncSchoolRegistry(uniauth([{ ...a, translations: { 'zh-TW': { name: '改名大學' } } }], {}, 2).env);
    expect(await schoolRow(a.id)).toMatchObject({ id: mine, name: '改名大學', staff_affiliations_json: '["x"]' });
    expect((await schoolRow(a.id))?.periods_json).toContain('08:00');
  });

  it('links by a school sign-in domain when the names differ, and not when two schools would fit', async () => {
    const mine = await createSchool('Old Short Name');
    const r = record();
    await d1
      .prepare(
        `INSERT INTO school_sso (school_id, authorization_endpoint, token_endpoint, client_id, email_domains_json, updated_at)
       VALUES (?, 'https://x.test/a', 'https://x.test/t', 'c', ?, 0)`,
      )
      .bind(mine, JSON.stringify([r.emailDomain]))
      .run();
    await syncSchoolRegistry(uniauth([r]).env, { full: true });
    expect(await localId(r.id)).toBe(mine);

    const twinName = `Twin ${seq}`;
    const lonely = await createSchool(twinName);
    const t1 = record({ translations: { 'zh-TW': { name: twinName } } });
    const t2 = record({ translations: { 'zh-TW': { name: twinName } } });
    await syncSchoolRegistry(uniauth([t1, t2]).env, { full: true });
    // Neither takes the existing one; both exist, under names that differ.
    expect(await localId(t1.id)).not.toBe(lonely);
    expect(await localId(t2.id)).not.toBe(lonely);
    expect((await schoolRow(t1.id))?.name).toBe(`${twinName} (${t1.id})`);
  });

  it('a school.changed event fetches from just before that version; local accounts ignore it', async () => {
    const r = record();
    const u = uniauth([r], {}, 7);
    await syncSchoolRegistry(u.env, { full: true });
    const ack = vi.fn();
    const send = (e: typeof u.env, version: number) =>
      handleUniAuthEvents(
        { messages: [{ body: { type: 'school.changed', version, eventId: crypto.randomUUID(), at: 0 }, ack, retry: vi.fn() }] } as never,
        e,
      );
    // Already at 7: the announced version is read again all the same.
    await send(u.env, 7);
    expect(u.rpc.listSchools).toHaveBeenLastCalledWith({ since: 6 });
    expect(ack).toHaveBeenCalled();

    const local = vi.fn();
    await send(testEnv({ UNICOU_AUTH: { listSchools: local } as unknown as UniAuthRpc }), 9);
    expect(local).not.toHaveBeenCalled();
  });

  it('a school switched off in the registry leaves the picker, and keeps its row', async () => {
    const r = record();
    await syncSchoolRegistry(uniauth([r]).env, { full: true });
    const off = uniauth([{ ...r, isActive: false }], {}, 2);
    await syncSchoolRegistry(off.env, { full: true });
    const id = await localId(r.id);
    const listed = async (e = off.env) =>
      (await (await call('GET', '/schools', { env: e })).json<{ results: { id: string }[] }>()).results.some((s) => s.id === id);
    expect(await listed()).toBe(false);
    expect(await listed(testEnv())).toBe(true);
  });

  it('a platform admin can sync, correct a link, and cannot take a row that is in use', async () => {
    const r = record();
    const u = uniauth([r]);
    const h = await platformAdmin();
    const synced = await call('POST', '/admin/schools/registry-sync', { headers: h, env: u.env });
    expect(synced.status, await synced.clone().text()).toBe(200);
    const made = await localId(r.id);
    const mine = await createSchool(`Hand made ${seq}`);
    const link = () => call('PUT', `/admin/schools/${mine}/uniauth`, { headers: h, body: { uniauth_id: r.id }, env: u.env });

    const member = await createUser({ schoolId: made });
    expect(await errCode(await link())).toBe('admin.errSchoolInUse');
    await d1.prepare('UPDATE users SET school_id = NULL WHERE id = ?').bind(member.id).run();

    const linked = await link();
    expect(linked.status, await linked.clone().text()).toBe(200);
    expect(await linked.json()).toMatchObject({ id: mine, registry: { id: r.id, email_domains: [r.emailDomain] } });
    expect(await d1.prepare('SELECT 1 AS x FROM schools WHERE id = ?').bind(made).first()).toBeNull();

    const unlinked = await call('PUT', `/admin/schools/${mine}/uniauth`, { headers: h, body: { uniauth_id: null }, env: u.env });
    expect(await unlinked.json()).toMatchObject({ registry: null });
    const unknown = await call('PUT', `/admin/schools/${mine}/uniauth`, { headers: h, body: { uniauth_id: 'TW-NOPE' }, env: u.env });
    expect(unknown.status).toBe(400);
  });
});

describe('the school at sign-in', () => {
  const google = (user: TestUser, schools: UniAuthSchool[], over: Stub = {}) => {
    const u = uniauth(schools, { signInWithIdToken: () => ok({ user: au(user), consentsRequired: [] }), ...over });
    return call('POST', '/auth/google', {
      body: { credential: 'id-token-0123456789-abcdef', client: 'native' },
      env: u.env,
    });
  };

  it('is matched from the address, without making anyone a teacher', async () => {
    const r = record();
    const user = await createUser({ email: `new@${r.emailDomain}` });
    expect((await google(user, [r])).status).toBe(200);
    expect(await userRow(user.id)).toMatchObject({ role: 'student', school_id: await localId(r.id) });
  });

  it('never replaces a chosen school, and is not given to an admin', async () => {
    const r = record();
    const chosen = await createSchool(`Chosen ${seq}`);
    const user = await createUser({ email: `kept@${r.emailDomain}`, schoolId: chosen });
    await google(user, [r]);
    expect((await userRow(user.id))?.school_id).toBe(chosen);
    const admin = await createUser({ email: `boss@${r.emailDomain}`, role: 'admin', adminScope: 'school' });
    await google(admin, [r]);
    await exchange(admin, [r], { school: r.id, affiliation: 'staff' });
    expect(await userRow(admin.id)).toMatchObject({ role: 'admin', school_id: null });
  });

  it('does not stop the sign-in when the registry cannot be asked', async () => {
    const user = await createUser({ email: 'x@down.edu.tw' });
    const res = await google(user, [], { matchSchoolByEmail: () => Promise.reject(new Error('down')) });
    expect(res.status).toBe(200);
  });

  it('records what the school sign-in says: school, student number, affiliation', async () => {
    const r = record();
    const user = await createUser();
    await exchange(user, [r], { school: r.id, affiliation: 'student', studentNo: 'B1234' });
    expect(await userRow(user.id)).toEqual({ role: 'student', school_id: await localId(r.id), default_student_no: 'B1234' });
    expect(await identity(user.id)).toMatchObject({ uniauth_school_id: r.id, affiliation: 'student', student_no: 'B1234' });
  });
});

describe('a school sign-in that says staff', () => {
  it('makes a teacher at once, approves the waiting application and tells them', async () => {
    const r = record();
    await syncSchoolRegistry(uniauth([r]).env, { full: true });
    const user = await createUser();
    const h = await bearer(user);
    const applied = await call('POST', '/me/teacher-application', { headers: h, body: { school_id: null } });
    expect(applied.status).toBe(201);

    const { body, push } = await exchange(user, [r], { school: r.id, affiliation: 'faculty;member' });
    expect(body.user.role).toBe('teacher');
    expect(await userRow(user.id)).toMatchObject({ role: 'teacher', school_id: await localId(r.id) });
    expect(await d1.prepare('SELECT status, closed_via FROM teacher_applications WHERE user_id = ?').bind(user.id).first()).toEqual({
      status: 'approved',
      closed_via: 'sso',
    });
    expect(push.sent).toHaveLength(1);
  });

  it.each([undefined, 'student', 'faculty;student', 'staff@x.edu;student@x.edu', 'staff', '教職員', 'member', 'employee', 'alum'])(
    'affiliation %s does not',
    async (affiliation) => {
      const r = record();
      const user = await createUser();
      await exchange(user, [r], { school: r.id, ...(affiliation === undefined ? {} : { affiliation }) });
      expect((await userRow(user.id))?.role).toBe('student');
    },
  );

  it('follows the list the platform admin set for the school; an empty one means nobody', async () => {
    const r = record();
    await syncSchoolRegistry(uniauth([r]).env, { full: true });
    const id = await localId(r.id);
    const h = await platformAdmin();
    const rules = (staff_affiliations: string[] | null) =>
      call('PUT', `/admin/schools/${id}/teacher-rules`, {
        headers: h,
        body: { auto_approve_staff_domain: false, staff_affiliations },
        env: uniauth([r]).env,
      });
    expect((await rules(['教員'])).status).toBe(200);
    const a = await createUser();
    await exchange(a, [r], { school: r.id, affiliation: '教員' });
    expect((await userRow(a.id))?.role).toBe('teacher');
    await rules([]);
    const b = await createUser();
    await exchange(b, [r], { school: r.id, affiliation: 'faculty' });
    expect((await userRow(b.id))?.role).toBe('student');
  });

  it('does not undo an admin who rejected the application or took the role away', async () => {
    const r = record();
    const u = uniauth([r]);
    const h = await platformAdmin();
    const rejected = await createUser();
    const res = await call('POST', '/me/teacher-application', {
      headers: await bearer(rejected),
      body: { school_id: null },
      env: u.env,
    });
    const appId = (await res.json<{ application: { id: string } }>()).application.id;
    await call('POST', `/admin/teacher-applications/${appId}/reject`, { headers: h, body: { reason: 'no' }, env: u.env });
    await exchange(rejected, [r], { school: r.id, affiliation: 'faculty' });
    expect((await userRow(rejected.id))?.role).toBe('student');

    const demoted = await createUser();
    await exchange(demoted, [r], { school: r.id, affiliation: 'faculty' });
    const patch = async (role: string) => {
      const at = await d1.prepare('SELECT updated_at FROM users WHERE id = ?').bind(demoted.id).first<{ updated_at: number }>();
      const p = await call('PATCH', `/admin/users/${demoted.id}`, {
        headers: h,
        body: { expected_updated_at: at?.updated_at, role },
        env: u.env,
      });
      expect(p.status, await p.clone().text()).toBe(200);
    };
    await patch('student');
    await exchange(demoted, [r], { school: r.id, affiliation: 'faculty' });
    expect((await userRow(demoted.id))?.role).toBe('student');
    await patch('teacher');
    expect((await identity(demoted.id))?.auto_teacher_blocked_at).toBeNull();
  });

  it('confirms somebody who had made themselves a teacher (SDD §22.108), under the same conditions', async () => {
    const [r, off] = [record(), record({ isActive: false })];
    const u = await createUser({ role: 'teacher' });
    await d1.prepare('INSERT INTO self_teachers (user_id, since) VALUES (?, 1)').bind(u.id).run();
    const unproven = async () => (await d1.prepare('SELECT 1 AS x FROM self_teachers WHERE user_id = ?').bind(u.id).first()) !== null;
    await exchange(u, [r], { school: r.id, affiliation: 'student' });
    expect(await unproven()).toBe(true);
    await exchange(u, [off], { school: off.id, affiliation: 'faculty' });
    expect(await unproven()).toBe(true);
    // An admin has said they are no teacher.
    await d1.prepare('UPDATE user_school_identities SET auto_teacher_blocked_at = 1 WHERE user_id = ?').bind(u.id).run();
    await exchange(u, [r], { school: r.id, affiliation: 'faculty' });
    expect(await unproven()).toBe(true);
    await d1.prepare('UPDATE user_school_identities SET auto_teacher_blocked_at = NULL WHERE user_id = ?').bind(u.id).run();
    await exchange(u, [r], { school: r.id, affiliation: 'faculty' });
    expect([await unproven(), (await userRow(u.id))?.role]).toEqual([false, 'teacher']);
  });
});

describe('applications: the school address', () => {
  interface Row {
    id: string;
    school_email?: boolean;
    auto_rule?: string | null;
    overdue?: boolean;
  }

  async function apply(schools: UniAuthSchool[], target: UniAuthSchool, email: string) {
    const u = uniauth(schools);
    const user = await createUser({ email });
    const res = await call('POST', '/me/teacher-application', {
      headers: await bearer(user),
      body: { school_id: await localId(target.id) },
      env: u.env,
    });
    expect(res.status, await res.clone().text()).toBe(201);
    const state = await res.json<{ status: string; application: { id: string } }>();
    return { user, state, push: u.push, env: u.env };
  }

  async function queued(appId: string, e: ReturnType<typeof uniauth>['env'], status = 'pending'): Promise<Row | undefined> {
    const res = await call('GET', `/admin/teacher-applications?status=${status}&limit=100`, { headers: await platformAdmin(), env: e });
    return (await res.json<{ results: Row[] }>()).results.find((a) => a.id === appId);
  }

  it('is only marked for the reviewer, never approved by itself', async () => {
    const r = split();
    await syncSchoolRegistry(uniauth([r]).env, { full: true });
    const staff = await apply([r], r, `prof@${r.emailDomain}`);
    expect(staff.state.status).toBe('pending');
    expect((await userRow(staff.user.id))?.role).toBe('student');
    expect(await queued(staff.state.application.id, staff.env)).toMatchObject({ school_email: true, overdue: false });

    const pupil = await apply([r], r, `a123@${r.studentEmailDomain}`);
    expect(await queued(pupil.state.application.id, pupil.env)).toMatchObject({ school_email: false });
    const outside = await apply([r], r, `x${seq}@gmail.com`);
    expect(await queued(outside.state.application.id, outside.env)).toMatchObject({ school_email: false });
  });

  it('marks an application that has waited more than 48 hours', async () => {
    const r = record();
    await syncSchoolRegistry(uniauth([r]).env, { full: true });
    const a = await apply([r], r, `late@${r.emailDomain}`);
    await d1
      .prepare('UPDATE teacher_applications SET created_at = created_at - ? WHERE id = ?')
      .bind(POLICY.TEACHER_REVIEW_SLA + 1000, a.state.application.id)
      .run();
    expect(await queued(a.state.application.id, a.env)).toMatchObject({ overdue: true });
    // Local accounts: the answer is as it was.
    const local = await queued(a.state.application.id, testEnv());
    expect(local).not.toHaveProperty('overdue');
    expect(local).not.toHaveProperty('school_email');
  });

  it('is approved at once only where the admin switched it on, and only for an exact staff domain', async () => {
    const r = split();
    await syncSchoolRegistry(uniauth([r]).env, { full: true });
    const id = await localId(r.id);
    const on = await call('PUT', `/admin/schools/${id}/teacher-rules`, {
      headers: await platformAdmin(),
      body: { auto_approve_staff_domain: true, staff_affiliations: null },
      env: uniauth([r]).env,
    });
    expect(on.status, await on.clone().text()).toBe(200);

    const staff = await apply([r], r, `prof@${r.emailDomain}`);
    expect(staff.state.status).toBe('approved');
    expect((await userRow(staff.user.id))?.role).toBe('teacher');
    expect(staff.push.sent).toHaveLength(1);
    expect(await queued(staff.state.application.id, staff.env, 'approved')).toMatchObject({ auto_rule: 'staff_email' });

    for (const email of [
      `a1@${r.studentEmailDomain}`,
      `a2@cs.${r.studentEmailDomain}`,
      `old@alumni.${r.emailDomain}`,
      `y${seq}@gmail.com`,
    ]) {
      const other = await apply([r], r, email);
      expect(other.state.status, email).toBe('pending');
      expect((await userRow(other.user.id))?.role, email).toBe('student');
    }
    // The address is another school's: naming this one does not count.
    const r2 = record();
    await syncSchoolRegistry(uniauth([r2]).env, { full: true });
    expect((await apply([r, r2], r2, `prof2@${r.emailDomain}`)).state.status).toBe('pending');
  });

  it('without review (TEACHER_REVIEW=0) such an address already proves the teacher (SDD §22.108); any other does not', async () => {
    const r = split();
    await syncSchoolRegistry(uniauth([r]).env, { full: true });
    const id = await localId(r.id);
    await call('PUT', `/admin/schools/${id}/teacher-rules`, {
      headers: await platformAdmin(),
      body: { auto_approve_staff_domain: true, staff_affiliations: null },
      env: uniauth([r]).env,
    });
    const claim = async (email: string, blocked = false) => {
      const user = await createUser({ email });
      if (blocked)
        await d1.prepare('INSERT INTO user_school_identities (user_id, auto_teacher_blocked_at) VALUES (?, 1)').bind(user.id).run();
      const res = await call('POST', '/me/teacher-application', {
        headers: await bearer(user),
        body: { school_id: id },
        env: { ...uniauth([r]).env, TEACHER_REVIEW: '0' },
      });
      expect(res.status, await res.clone().text()).toBe(201);
      const row = await d1.prepare('SELECT 1 AS x FROM self_teachers WHERE user_id = ?').bind(user.id).first();
      return [(await userRow(user.id))?.role, row === null ? 'proven' : 'unproven'];
    };
    expect(await claim(`prof-a@${r.emailDomain}`)).toEqual(['teacher', 'proven']);
    expect(await claim(`prof-b@${r.emailDomain}`, true)).toEqual(['teacher', 'unproven']);
    expect(await claim(`z1@${r.studentEmailDomain}`)).toEqual(['teacher', 'unproven']);
  });

  it('cannot be switched on for a school whose students share the staff domain', async () => {
    const r = record();
    await syncSchoolRegistry(uniauth([r]).env, { full: true });
    const res = await call('PUT', `/admin/schools/${await localId(r.id)}/teacher-rules`, {
      headers: await platformAdmin(),
      body: { auto_approve_staff_domain: true, staff_affiliations: null },
      env: uniauth([r]).env,
    });
    expect(res.status).toBe(400);
    expect(await res.json()).toMatchObject({ error: { fields: { auto_approve_staff_domain: 'schools.validation.noStudentDomain' } } });
  });
});

describe('domain and affiliation rules', () => {
  const school = (domains: string[], student: string): SchoolRow =>
    ({ uniauthDomainsJson: JSON.stringify(domains), uniauthStudentDomain: student, staffAffiliationsJson: null }) as SchoolRow;

  it('the more specific domain decides between staff and students', () => {
    const subStudents = school(['x.edu', 'stu.x.edu'], 'stu.x.edu');
    expect(isSchoolEmail('a@x.edu', subStudents)).toBe(true);
    expect(isSchoolEmail('a@cs.x.edu', subStudents)).toBe(true);
    expect(isSchoolEmail('a@stu.x.edu', subStudents)).toBe(false);
    expect(isSchoolEmail('a@cs.stu.x.edu', subStudents)).toBe(false);
    const subStaff = school(['staff.x.edu'], 'x.edu');
    expect(isSchoolEmail('a@staff.x.edu', subStaff)).toBe(true);
    expect(isSchoolEmail('a@x.edu', subStaff)).toBe(false);
    expect(isSchoolEmail('a@evilx.edu', subStudents)).toBe(false);
  });

  it('reads several affiliations, with or without a scope', () => {
    const s = school([], '');
    expect(isStaffAffiliation('Faculty@x.edu', s)).toBe(true);
    expect(isStaffAffiliation('member, 專任教師', s)).toBe(true);
    expect(isStaffAffiliation('faculty|學生', s)).toBe(false);
    expect(isStaffAffiliation('', s)).toBe(false);
  });
});

describe('school sign-in goes through CycleUni', () => {
  const b64 = async (s: string) =>
    btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)))))
      .replaceAll('+', '-')
      .replaceAll('/', '_')
      .replace(/=+$/, '');

  function ssoStub(r: UniAuthSchool, user: TestUser, amr = 'sso') {
    return uniauth([r], {
      exchangeCode: vi.fn(() =>
        ok({
          user: au(user),
          ctx: { authTime: Date.now(), amr: [amr], schoolId: r.id, schoolClaims: { affiliation: 'faculty' } },
          consentsRequired: [],
        }),
      ),
      checkSession: () => ok({ status: 'ok', tokenVersion: 3, consentsOutdated: false, user: au(user) }),
    });
  }

  it('lists the schools UniAuth can sign in, under their ids here', async () => {
    const r = record();
    const res = await call('GET', '/status', { env: uniauth([r]).env });
    expect(await res.json()).toMatchObject({
      sso_schools: [{ id: await localId(r.id), name: (await schoolRow(r.id))?.name, button_label: null }],
    });
    // The list is kept for 30 s (it also rides on GET /status): drop that copy to see what UniAuth being down looks like.
    const down = uniauth([], { listSsoSchools: () => Promise.reject(new Error('down')) });
    await bumpVersions(down.env, ['sso-schools']);
    expect(await (await call('GET', '/status', { env: down.env })).json()).toMatchObject({ sso_schools: [] });
  });

  it('reads all the listed schools at once, in the order of UniAuth, and fetches one no sync has brought yet', async () => {
    const [a, b, c, missing, closed] = [record(), record(), record(), record(), record({ isActive: false })];
    const known = uniauth([a, b, c]);
    await syncSchoolRegistry(known.env, { full: true });
    const list = async (listed: UniAuthSchool[]) => {
      const u = uniauth(listed);
      await bumpVersions(u.env, ['sso-schools']);
      const sent: string[] = [];
      setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
      try {
        const res = await call('GET', '/status', { env: u.env });
        const { sso_schools } = await res.json<{ sso_schools: { id: string; name: string }[] }>();
        return { ids: sso_schools.map((r) => r.id), statements: sent.length, rpc: u.rpc };
      } finally {
        setQueryProbe(undefined);
      }
    };
    // The version of the cached list, then the schools.
    const three = await list([c, a, b]);
    expect(three.ids).toEqual([await localId(c.id), await localId(a.id), await localId(b.id)]);
    expect(three.statements).toBe(2);
    expect(three.rpc.getSchool).not.toHaveBeenCalled();

    const five = await list([b, missing, closed, a]);
    expect(five.ids).toEqual([await localId(b.id), await localId(missing.id), await localId(a.id)]);
    expect(five.rpc.getSchool).toHaveBeenCalledTimes(2);
  });

  it('web: start sends the browser to CycleUni, the callback signs in with its code', async () => {
    const r = record();
    const user = await createUser();
    const u = ssoStub(r, user);
    await syncSchoolRegistry(u.env, { full: true });
    const start = await call('GET', `/auth/sso/${await localId(r.id)}/start?return_to=/courses`, { env: u.env, browser: false });
    expect(start.status).toBe(302);
    const to = new URL(start.headers.get('Location') ?? '');
    expect(to.origin + to.pathname).toBe('https://cycleuni.test/account/authorize');
    expect(Object.fromEntries(to.searchParams)).toMatchObject({
      client_id: 'unicou',
      school: r.id,
      prompt: 'login',
      code_challenge_method: 'S256',
      redirect_uri: 'http://localhost:8787/api/v1/auth/sso/callback',
    });
    expect(to.searchParams.has('fresh')).toBe(false);
    // Signed out in this browser before: nobody still signed in at CycleUni may answer (lib/signedOut.ts).
    const headers = { Cookie: `uc_signed_out=${Date.now() - 1000}` };
    const after = await call('GET', `/auth/sso/${await localId(r.id)}/start`, { env: u.env, browser: false, headers });
    expect(new URL(after.headers.get('Location') ?? '').searchParams.get('fresh')).toBe('1');
    const binding = cookieValue(setCookies(start).get('__Host-uc_sso'));
    const cb = await call('GET', `/auth/sso/callback?code=the-code&state=${to.searchParams.get('state')}`, {
      env: u.env,
      browser: false,
      headers: { Cookie: `__Host-uc_sso=${binding}` },
    });
    expect(cb.headers.get('Location')).toBe('/courses');
    expect(cb.headers.getSetCookie().join()).toContain('uc_rt');
    const asked = vi.mocked(u.rpc.exchangeCode as (i: { codeVerifier: string }) => unknown).mock.calls[0]?.[0];
    expect(await b64(asked?.codeVerifier ?? '')).toBe(to.searchParams.get('code_challenge'));
    expect(await userRow(user.id)).toMatchObject({ role: 'teacher', school_id: await localId(r.id) });
  });

  it.each([
    ['sso', 200],
    ['pwd', 403],
  ])(
    'native: hand-off code, then a session checked with UniAuth; signed in there with %s, the admin API answers %i',
    async (amr, admitted) => {
      const r = record();
      const user = await createUser({ role: 'admin' });
      const u = ssoStub(r, user, amr);
      await syncSchoolRegistry(u.env, { full: true });
      const verifier = 'n'.repeat(43);
      const start = await call('GET', `/auth/sso/${await localId(r.id)}/start?client=native&code_challenge=${await b64(verifier)}`, {
        env: u.env,
        browser: false,
      });
      const state = new URL(start.headers.get('Location') ?? '').searchParams.get('state');
      const cb = await call('GET', `/auth/sso/callback?code=the-code&state=${state}`, { env: u.env, browser: false });
      const back = cb.headers.get('Location') ?? '';
      expect(back.startsWith('com.cycleuni.unicou:/sso?code=')).toBe(true);
      const done = await call('POST', '/auth/sso/exchange', {
        body: { code: new URL(back).searchParams.get('code'), code_verifier: verifier },
        env: u.env,
        browser: false,
      });
      expect(done.status, await done.clone().text()).toBe(200);
      expect(
        await d1.prepare('SELECT auth_token_version FROM refresh_tokens WHERE user_id = ? AND revoked_at IS NULL').bind(user.id).first(),
      ).toEqual({ auth_token_version: 3 });
      const { access_token } = await done.json<{ access_token: string }>();
      const overview = await call('GET', '/admin/overview', {
        headers: { Authorization: `Bearer ${access_token}` },
        env: { ...u.env, ADMIN_PASSKEY_REQUIRED: '1' },
      });
      expect(overview.status).toBe(admitted);
    },
  );

  it('desktop: CycleUni page without a school, the answer goes to the port of this computer the app listens on', async () => {
    const user = await createUser();
    const u = ssoStub(record(), user, 'pwd');
    const verifier = 'd'.repeat(43);
    const challenge = await b64(verifier);
    const begin = async (query: string, env = u.env) => {
      const res = await call('GET', `/auth/sso/account/start?${query}`, { env, browser: false });
      return { res, to: new URL(res.headers.get('Location') ?? 'none:') };
    };
    const callback = (query: string) => call('GET', `/auth/sso/callback?${query}`, { env: u.env, browser: false });

    const { res, to } = await begin(`code_challenge=${challenge}&port=50123&method=google`);
    expect(res.status).toBe(302);
    expect(to.origin + to.pathname).toBe('https://cycleuni.test/account/authorize');
    expect(Object.fromEntries(to.searchParams)).toMatchObject({
      client_id: 'unicou',
      prompt: 'login',
      fresh: '1', // the app's last sign-out left no mark in the system's browser
      method: 'google',
      redirect_uri: 'http://localhost:8787/api/v1/auth/sso/callback',
    });
    expect(to.searchParams.has('school')).toBe(false);
    const cb = await callback(`code=the-code&state=${to.searchParams.get('state')}`);
    const back = new URL(cb.headers.get('Location') ?? '');
    expect(back.origin + back.pathname).toBe('http://127.0.0.1:50123/sso');
    const done = await call('POST', '/auth/sso/exchange', {
      body: { code: back.searchParams.get('code'), code_verifier: verifier },
      env: u.env,
      browser: false,
    });
    expect(done.status, await done.clone().text()).toBe(200);

    // Cancelled on CycleUni's page: the app hears of it at the same address.
    const second = await begin(`code_challenge=${challenge}&port=50124`);
    const denied = await callback(`error=access_denied&state=${second.to.searchParams.get('state')}`);
    expect(denied.headers.get('Location')).toBe('http://127.0.0.1:50124/sso?sso_error=auth.errSchoolSsoFailed');

    // Without a port (macOS): the app's URI scheme, as on iOS.
    const third = await begin(`code_challenge=${challenge}`);
    const mac = await callback(`code=the-code&state=${third.to.searchParams.get('state')}`);
    expect(mac.headers.get('Location')).toMatch(/^com\.cycleuni\.unicou:\/sso\?code=/);

    // Only a port, never an address; and always the app's PKCE challenge.
    for (const bad of [`code_challenge=${challenge}&port=evil.test`, `code_challenge=${challenge}&port=80`, 'port=50125']) {
      expect((await begin(bad)).res.status, bad).toBe(400);
    }
  });

  describe('the apps confirm an identity with the same trip', () => {
    const verifier = 'r'.repeat(43);
    /** To CycleUni's page and back: what the app's address carries. */
    const trip = async (e: Env, query = '') => {
      const start = await call('GET', `/auth/sso/account/start?code_challenge=${await b64(verifier)}${query}`, { env: e, browser: false });
      const to = new URL(start.headers.get('Location') ?? '').searchParams;
      const cb = await call('GET', `/auth/sso/callback?code=the-code&state=${to.get('state')}`, { env: e, browser: false });
      return { to, back: new URL(cb.headers.get('Location') ?? '') };
    };
    const signIn = async (e: Env): Promise<{ access_token: string }> => {
      const code = (await trip(e)).back.searchParams.get('code');
      const res = await call('POST', '/auth/sso/exchange', { body: { code, code_verifier: verifier }, env: e, browser: false });
      expect(res.status, await res.clone().text()).toBeLessThan(300);
      return res.json();
    };
    const reauth = (s: { access_token: string }, e: Env) =>
      call('POST', '/auth/reauth', {
        body: {
          provider: 'account_center',
          code: 'the-code',
          code_verifier: verifier,
          redirect_uri: 'https://app.test/api/v1/auth/sso/callback',
        },
        headers: { Authorization: `Bearer ${s.access_token}` },
        env: e,
        browser: false,
      });

    it.each([
      ['', 'com.cycleuni.unicou:/sso?code=the-code'],
      ['&port=50123', 'http://127.0.0.1:50123/sso?code=the-code'],
    ])("CycleUni's code goes on to the app that made the challenge, unredeemed%s", async (port, address) => {
      const u = ssoStub(record(), await createUser());
      const { to, back } = await trip(u.env, `&reauth=1&method=google${port}`);
      expect(Object.fromEntries(to)).toMatchObject({ prompt: 'login', method: 'google', code_challenge: await b64(verifier) });
      expect(to.has('fresh')).toBe(false);
      expect(back.toString()).toBe(address);
      expect(u.rpc.exchangeCode).not.toHaveBeenCalled();
    });

    it('the app redeems it: a new session replaces the old one', async () => {
      const user = await createUser();
      const u = ssoStub(record(), user, 'google');
      const s = await signIn(u.env);
      await trip(u.env, '&reauth=1');
      const res = await reauth(s, u.env);
      expect(res.status, await res.clone().text()).toBe(200);
      const next = await res.json<{ access_token: string }>();
      const me = async (x: { access_token: string }) =>
        (await call('GET', '/me', { headers: { Authorization: `Bearer ${x.access_token}` }, env: u.env, browser: false })).status;
      expect([await me(next), await me(s)]).toEqual([200, 401]);
      expect(u.rpc.exchangeCode).toHaveBeenLastCalledWith({
        code: 'the-code',
        codeVerifier: verifier,
        redirectUri: 'https://app.test/api/v1/auth/sso/callback',
      });
    });

    it('someone else signing in there proves nothing, and gets no account here', async () => {
      const mine = ssoStub(record(), await createUser());
      const s = await signIn(mine.env);
      const stranger = { ...(await createUser()), id: crypto.randomUUID(), email: `stranger${++seq}@example.com` };
      const other = ssoStub(record(), stranger);
      await trip(other.env, '&reauth=1');
      expect(await errCode(await reauth(s, other.env))).toBe('auth.errReauthWrongAccount');
      expect(await userRow(stranger.id)).toBeNull();
    });

    it('is nothing to an API with accounts of its own', async () => {
      const res = await call('GET', `/auth/sso/account/start?code_challenge=${await b64(verifier)}&reauth=1`, {
        env: testEnv({ AUTH_BACKEND: 'local' }),
        browser: false,
      });
      expect(await errCode(res)).toBe('auth.errSchoolSsoUnavailable');
    });
  });

  it('a school the registry does not know has no sign-in, and its provider is no longer configured here', async () => {
    const mine = await createSchool(`Only here ${++seq}`);
    const u = uniauth([]);
    const start = await call('GET', `/auth/sso/${mine}/start`, { env: u.env, browser: false });
    expect(await errCode(start)).toBe('auth.errSchoolSsoUnavailable');
    const put = await call('PUT', `/admin/schools/${mine}/sso`, {
      headers: await platformAdmin(),
      body: { enabled: false, authorization_endpoint: 'https://x.test/a', token_endpoint: 'https://x.test/t', client_id: 'c' },
      env: u.env,
    });
    expect(await errCode(put)).toBe('auth.errManagedByAccountCenter');
  });
});

describe('local accounts', () => {
  it('have none of it', async () => {
    const h = await platformAdmin();
    expect((await call('POST', '/admin/schools/registry-sync', { headers: h })).status).toBe(404);
    const list = await (await call('GET', '/admin/schools', { headers: h })).json<{ results: object[] }>();
    for (const s of list.results) {
      expect(s).not.toHaveProperty('registry');
      expect(s).not.toHaveProperty('teacher_rules');
    }
  });
});
