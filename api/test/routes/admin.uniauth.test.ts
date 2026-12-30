/**
 * AUTH_BACKEND=uniauth (docs/04-admin.md §2): a school's administrators are UniAuth's grants, asked on every admin request.
 * The status side of every route × job is in test/authz/schoolJobs.test.ts.
 */
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../../src/lib/ids';
import { signJwt } from '../../src/lib/jwt';
import { nowSeconds } from '../../src/lib/time';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createCourse, createSchool, createUser } from '../helpers/fixtures';
import { JOBS, linkedSchool, staffDirectory, uniauthIdOf, type Job } from '../helpers/staff';
import { d1 } from '../pg';

type Staff = ReturnType<typeof staffDirectory>;
type Page<T> = { results: T[] };

const get = async (staff: Staff, path: string, user: { id: string }) =>
  call('GET', `/admin/${path}`, { headers: await bearer(user), env: staff.env });
const send = async (staff: Staff, method: string, path: string, user: { id: string }, body?: unknown) =>
  call(method, `/admin/${path}`, { headers: await bearer(user), env: staff.env, ...(body === undefined ? {} : { body }) });
const updatedAt = async (id: string) =>
  (await d1.prepare('SELECT updated_at FROM users WHERE id = ?').bind(id).first<{ updated_at: number }>())?.updated_at ?? 0;
const status = async (res: Response) => (res.status < 400 ? res.status : `${res.status} ${await errCode(res)}`);

/** A linked school with a teacher of it who holds [job] there. */
async function administrator(job: Job = 'school_owner') {
  const school = await linkedSchool();
  const who = await createUser({ role: 'teacher', schoolId: school });
  const staff = staffDirectory();
  staff.grant(who, school, job);
  return { school, who, staff };
}

describe('which school a request is about', () => {
  it('with one school it needs no school_id; with several it does; another school is refused; the path wins', async () => {
    const { school, who, staff } = await administrator();
    expect(await status(await get(staff, 'overview', who))).toBe(200);
    expect(await status(await get(staff, `overview?school_id=${school}`, who))).toBe(200);

    const second = await linkedSchool();
    const foreign = await linkedSchool();
    staff.grant(who, second, 'school_it');
    expect(await status(await get(staff, 'overview', who))).toBe('400 admin.errSchoolRequired');
    expect(await status(await get(staff, `overview?school_id=${second}`, who))).toBe(200);
    for (const path of [
      `overview?school_id=${foreign}`,
      'overview?school_id=',
      `schools/${foreign}/periods`,
      `schools/${school}/periods?school_id=${foreign}`,
    ])
      expect(await status(await get(staff, path, who)), path).toBe('403 admin.errForbiddenTarget');
    // The path needs no school_id, and one that says otherwise is refused.
    expect(await status(await get(staff, `schools/${school}/periods`, who))).toBe(200);
    expect(await status(await get(staff, `schools/${school}/periods?school_id=${second}`, who))).toBe('400 common.errValidation');

    // Each school with its own job: IT writes no periods.
    const periods = { periods: [{ label: '1', start_time: '08:10', end_time: '09:00' }] };
    expect(await status(await send(staff, 'PUT', `schools/${second}/periods`, who, periods))).toBe('403 common.errForbidden');
    expect(await status(await send(staff, 'PUT', `schools/${school}/periods`, who, periods))).toBe(200);
  });

  it('platform admins reach every school, and school_id narrows their lists', async () => {
    const school = await linkedSchool();
    const teacher = await createUser({ role: 'teacher', schoolId: school });
    const cid = await createCourse(teacher);
    const platform = await createUser({ role: 'admin' });
    const staff = staffDirectory();
    const ids = async (path: string) => (await (await get(staff, path, platform)).json<Page<{ id: string }>>()).results.map((c) => c.id);
    expect(await ids(`courses?school_id=${school}`)).toEqual([cid]);
    expect(await status(await get(staff, `courses/${cid}?school_id=${uuidv7()}`, platform))).toBe(200);
    expect(staff.asked).toEqual([]);
  });
});

describe('grants are asked for, not remembered', () => {
  it('a removed grant ends access at the next request, with one question per request', async () => {
    const { who, staff } = await administrator();
    expect(await status(await get(staff, 'courses', who))).toBe(200);
    expect(staff.asked).toEqual([who.id]);
    staff.revoke(who);
    expect(await status(await get(staff, 'courses', who))).toBe('403 common.errForbidden');
    expect(staff.asked).toEqual([who.id, who.id]);
  });

  it('a dormant role asks for a sign-in at the account center', async () => {
    const { who, staff } = await administrator();
    staff.sleep(who);
    const res = await get(staff, 'me', who);
    expect(res.status).toBe(403);
    expect((await res.json<{ error: { code: string; via?: string } }>()).error).toMatchObject({
      code: 'auth.errSecondFactorRequired',
      via: 'account_center',
    });
  });

  it('no answer is 503 for school administrators; platform admins work and are never asked about', async () => {
    const { school, who, staff } = await administrator();
    const platform = await createUser({ role: 'admin' });
    const both = await createUser({ role: 'admin', adminScope: 'super' });
    staff.grant(both, school, 'school_it');
    staff.silence();
    expect(await status(await get(staff, 'overview', who))).toBe('503 common.errUnavailable');
    expect(await status(await get(staff, 'overview', platform))).toBe(200);
    expect(await status(await get(staff, 'settings/periods', both))).toBe(200);
    expect(staff.asked).toEqual([who.id]);
  });

  it('users.admin_scope counts for nothing, and a global or unknown school grant gives nothing', async () => {
    const school = await linkedSchool();
    const leftover = await createUser({ role: 'admin', adminScope: 'school', schoolId: school });
    const staff = staffDirectory();
    for (const path of ['me', 'overview', 'users', `schools/${school}/periods`])
      expect(await status(await get(staff, path, leftover)), path).toBe('403 common.errForbidden');
    // A school UniCou does not have.
    staff.grant(leftover, uuidv7(), 'school_owner');
    expect(await status(await get(staff, 'overview', leftover))).toBe('403 common.errForbidden');
  });

  it('an AI tool is never a school administrator', async () => {
    const { who, staff } = await administrator();
    const token = await signJwt(
      testEnv().SECRET_KEY,
      'access',
      who.id,
      { auth_time: nowSeconds(), fam: uuidv7(), tv: 0, mcp: { scopes: ['admin:read'] } },
      { ttlSeconds: 60 },
    );
    const res = await call('GET', '/admin/overview', { headers: { Authorization: `Bearer ${token}` }, env: staff.env, browser: false });
    expect(await status(res)).toBe('403 common.errForbidden');
    expect(staff.asked).toEqual([]);
  });

  it('two-step verification, where required, applies to school administrators too', async () => {
    const { school, who } = await administrator();
    const staff = staffDirectory({ ADMIN_PASSKEY_REQUIRED: '1' });
    staff.grant(who, school, 'school_owner');
    expect(await status(await get(staff, 'overview', who))).toBe('403 auth.errSecondFactorRequired');
  });
});

describe('GET /admin/me', () => {
  it('lists the schools and what may be done in each', async () => {
    const school = await linkedSchool(`A ${uuidv7()}`);
    const second = await linkedSchool(`B ${uuidv7()}`);
    const who = await createUser();
    const staff = staffDirectory();
    staff.grant(who, school, 'school_it');
    staff.grant(who, second, 'school_academic');
    const me = await (await get(staff, `me?school_id=${uuidv7()}`, who)).json<{ schools: { id: string }[] }>();
    expect(me).toMatchObject({
      platform: false,
      super: false,
      schools: [
        { id: school, uniauth_id: uniauthIdOf(school), permissions: JOBS.school_it },
        { id: second, uniauth_id: uniauthIdOf(second), permissions: JOBS.school_academic },
      ],
    });
    const platform = await createUser({ role: 'admin', adminScope: 'super' });
    expect(await (await get(staff, 'me', platform)).json()).toEqual({ platform: true, super: true, schools: [] });
  });
});

describe('a teacher who administers a school', () => {
  it('keeps teaching and may change their own school', async () => {
    const { who, staff } = await administrator();
    const other = await createSchool();
    const headers = await bearer(who);
    expect((await call('POST', '/courses', { headers, env: staff.env, body: { title: 'Still mine' } })).status).toBe(201);
    const res = await call('PATCH', '/me', { headers, env: staff.env, body: { school_id: other } });
    expect(res.status, await res.clone().text()).toBe(200);
  });
});

describe('writes on people', () => {
  it('nobody who administers a school or the platform is changed by a school administrator', async () => {
    const { school, who, staff } = await administrator();
    const elsewhere = await linkedSchool();
    const colleague = await createUser({ role: 'teacher', schoolId: school });
    staff.grant(colleague, elsewhere, 'school_academic');
    const sleeper = await createUser({ schoolId: school });
    staff.sleep(sleeper);
    const platform = await createUser({ role: 'admin', schoolId: school });
    const plain = await createUser({ schoolId: school });
    const ban = async (u: { id: string }) =>
      status(await send(staff, 'PATCH', `users/${u.id}`, who, { expected_updated_at: await updatedAt(u.id), is_banned: true }));
    for (const target of [colleague, sleeper, platform]) expect(await ban(target)).toBe('403 admin.errForbiddenTarget');
    staff.asked.length = 0;
    expect(await ban(plain)).toBe(200);
    expect(staff.asked).toEqual([who.id, plain.id]);
  });

  it('nor promoted by approving their teacher application', async () => {
    const { school, who, staff } = await administrator();
    const applicant = await createUser({ schoolId: school });
    staff.grant(applicant, school, 'school_it');
    const appId = uuidv7();
    await d1
      .prepare(
        `INSERT INTO teacher_applications (id, user_id, school_id, status, created_at, updated_at) VALUES (?, ?, ?, 'pending', 1, 1)`,
      )
      .bind(appId, applicant.id, school)
      .run();
    expect(await status(await send(staff, 'POST', `teacher-applications/${appId}/approve`, who))).toBe('403 admin.errForbiddenTarget');
  });

  it('admin_scope=school is not granted here any more, only taken back', async () => {
    const staff = staffDirectory();
    const school = await linkedSchool();
    const platform = await createUser({ role: 'admin', adminScope: 'super' });
    const patch = async (u: { id: string }, body: Record<string, unknown>) =>
      status(await send(staff, 'PATCH', `users/${u.id}`, platform, { expected_updated_at: await updatedAt(u.id), ...body }));
    const user = await createUser({ schoolId: school });
    expect(await patch(user, { role: 'admin', admin_scope: 'school' })).toBe('409 admin.errRolesInUniauth');
    const former = await createUser({ role: 'teacher', adminScope: 'school', schoolId: school });
    expect(await patch(former, { role: 'admin' })).toBe('409 admin.errRolesInUniauth');
    const leftover = await createUser({ role: 'admin', adminScope: 'school', schoolId: school });
    expect(await patch(leftover, { is_banned: false })).toBe(200);
    expect(await patch(leftover, { role: 'teacher' })).toBe(200);
  });
});

describe('what the jobs see', () => {
  it('without the teaching job, courses carry no address and are not searched by one', async () => {
    const { school, who, staff } = await administrator('school_it');
    const teacher = await createUser({ role: 'teacher', schoolId: school });
    const cid = await createCourse(teacher);
    const one = await (await get(staff, `courses/${cid}`, who)).json<{ owner: { email: string | null } }>();
    expect(one.owner.email).toBeNull();
    const list = await (await get(staff, 'courses', who)).text();
    expect(list).not.toContain(teacher.email);
    expect((await (await get(staff, `courses?q=${encodeURIComponent(teacher.email)}`, who)).json<Page<unknown>>()).results).toEqual([]);

    staff.grant(who, school, 'school_academic');
    const seen = await (await get(staff, `courses/${cid}`, who)).json<{ owner: { email: string | null } }>();
    expect(seen.owner.email).toBe(teacher.email);
  });
});

describe('the course teacher and the teacher rules, for a school', () => {
  async function ownerless() {
    const { school, who, staff } = await administrator('school_academic');
    const domain = `d${school.slice(-12)}.edu`;
    await d1
      .prepare('UPDATE schools SET uniauth_domains_json = ? WHERE id = ?')
      .bind(JSON.stringify([domain]), school)
      .run();
    const gone = await createUser({ role: 'teacher', schoolId: school });
    const cid = await createCourse(gone);
    await d1.prepare('UPDATE courses SET owner_deleted_at = 1, archived_at = 1 WHERE id = ?').bind(cid).run();
    const assign = async (email: string) => send(staff, 'POST', `courses/${cid}/teacher`, who, { email });
    return { school, who, staff, domain, cid, assign };
  }

  it('only one of the school’s own people, and a foreign address tells nothing about accounts', async () => {
    const t = await ownerless();
    const foreign = await createUser({ role: 'teacher', email: `x-${uuidv7()}@elsewhere.test` });
    const answers = [];
    for (const email of [foreign.email, `nobody-${uuidv7()}@elsewhere.test`]) {
      const res = await t.assign(email);
      answers.push([res.status, await res.json()]);
    }
    expect(answers[0]).toEqual(answers[1]);
    expect(answers[0]).toMatchObject([400, { error: { fields: { email: 'schools.validation.rosterStaffDomain' } } }]);
    const own = await createUser({ role: 'teacher', email: `t-${uuidv7()}@${t.domain}` });
    expect(await status(await t.assign(own.email))).toBe(200);
    expect(
      await d1
        .prepare(`SELECT school_id FROM audit_events WHERE course_id = ? AND action = 'admin.course_teacher_assign'`)
        .bind(t.cid)
        .first(),
    ).toEqual({ school_id: t.school });
  });

  it('teacher rules are set for that school', async () => {
    const t = await ownerless();
    const rules = { auto_approve_staff_domain: false, staff_affiliations: ['faculty'] };
    expect(await status(await send(t.staff, 'PUT', `schools/${t.school}/teacher-rules`, t.who, rules))).toBe(200);
  });
});

describe('the log of a school', () => {
  type Row = { action: string; target_id: string | null };

  it('holds that school’s actions only, without address and browser', async () => {
    const { school, who, staff } = await administrator();
    const other = await linkedSchool();
    const platform = await createUser({ role: 'admin' });
    const teacher = await createUser({ role: 'teacher', schoolId: school });
    const cid = await createCourse(teacher);
    const student = await createUser({ schoolId: school });
    const headers = { ...(await bearer(platform)), 'CF-Connecting-IP': '203.0.113.9', 'User-Agent': 'TestAgent' };
    const patch = async (path: string, body: unknown) => {
      expect((await call('PATCH', `/admin/${path}`, { headers, env: staff.env, body })).status, path).toBe(200);
    };
    await patch(`courses/${cid}`, { archived: true });
    await patch(`users/${student.id}`, { expected_updated_at: await updatedAt(student.id), is_banned: true });
    await patch(`schools/${school}`, { name: `Renamed ${uuidv7()}` });
    await patch(`schools/${other}`, { name: `Renamed ${uuidv7()}` });

    const res = await get(staff, 'audit', who);
    const text = await res.text();
    expect(text).not.toContain('203.0.113.9');
    expect(text).not.toContain('TestAgent');
    const mine = (JSON.parse(text) as Page<Row>).results;
    expect(mine.map((r) => r.action).sort()).toEqual(['admin.user_update', 'course.archive', 'school.update']);
    expect(mine.map((r) => r.target_id)).not.toContain(other);

    const narrowed = await (await get(staff, `audit?school_id=${other}`, platform)).json<Page<Row>>();
    expect(narrowed.results.map((r) => [r.action, r.target_id])).toEqual([['school.update', other]]);
    expect(await status(await get(staff, `audit?school_id=${other}`, who))).toBe('403 admin.errForbiddenTarget');
  });
});
