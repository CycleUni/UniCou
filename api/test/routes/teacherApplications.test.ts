import { d1 } from '../pg';
/** A-07 / SDD §22.33: teacher applications — the applicant, the reviewers, and the trusted sources that close them. */
import { describe, expect, it } from 'vitest';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { handleUniAuthEvents } from '../../src/queues/uniauthEvents';
import { resolveProviderAccount } from '../../src/services/accounts/auth';
import { mergeData } from '../../src/services/accounts/linking';
import { pushContent } from '../../src/services/notify/push';
import { call, errCode, fakeQueue, pushItems, testEnv } from '../helpers/app';
import { bearer, createSchool, createUser } from '../helpers/fixtures';

interface State {
  status: 'none' | 'pending' | 'approved' | 'rejected';
  application: {
    id: string;
    school: { id: string; name: string } | null;
    status: string;
    reject_reason: string | null;
    closed_via: string | null;
  } | null;
}

const body = (school_id: string | null, extra: Record<string, unknown> = {}) => ({ school_id, ...extra });

async function apply(h: Record<string, string>, school_id: string | null = null, extra: Record<string, unknown> = {}) {
  return call('POST', '/me/teacher-application', { headers: h, body: body(school_id, extra) });
}

async function state(h: Record<string, string>): Promise<State> {
  return (await call('GET', '/me/teacher-application', { headers: h })).json<State>();
}

async function role(id: string): Promise<string | undefined> {
  return (await d1.prepare(`SELECT role FROM users WHERE id = ?`).bind(id).first<{ role: string }>())?.role;
}

async function appRow(id: string) {
  return d1
    .prepare(`SELECT status, closed_via, user_id FROM teacher_applications WHERE id = ?`)
    .bind(id)
    .first<{ status: string; closed_via: string | null; user_id: string }>();
}

async function auditCount(action: string, targetId: string): Promise<number> {
  return (
    (
      await d1
        .prepare(`SELECT COUNT(*) AS n FROM audit_events WHERE action = ? AND target_id = ?`)
        .bind(action, targetId)
        .first<{ n: number }>()
    )?.n ?? 0
  );
}

/** A student with a pending application; returns its id. */
async function applicant(schoolId: string | null = null) {
  const u = await createUser();
  const h = await bearer(u);
  const res = await apply(h, schoolId);
  expect(res.status, await res.clone().text()).toBe(201);
  const s = await res.json<State>();
  return { u, h, appId: s.application?.id ?? '' };
}

describe('applicant', () => {
  it('submits, shows as pending in GET /me, stays a student, and cannot apply twice', async () => {
    const school = await createSchool('申請大學');
    const { u, h, appId } = await applicant(school);
    const me = await (await call('GET', '/me', { headers: h })).json<{ role: string; teacher_application: State }>();
    expect(me.role).toBe('student');
    expect(me.teacher_application).toMatchObject({
      status: 'pending',
      application: { id: appId, school: { id: school, name: '申請大學' } },
    });
    // Nothing the applicant types in is collected (migration 0001_init.sql).
    expect(me.teacher_application.application).not.toHaveProperty('unit_title');
    expect(me.teacher_application.application).not.toHaveProperty('note');
    // A full student meanwhile: no course creation.
    expect((await call('POST', '/courses', { body: { title: 'x' }, headers: h })).status).toBe(403);
    const again = await apply(h, school);
    expect(again.status).toBe(409);
    expect(await errCode(again)).toBe('users.errTeacherApplicationPending');
    expect(await auditCount('teacher_application.submit', appId)).toBe(1);
    expect(await role(u.id)).toBe('student');
  });

  it('a fresh account has status none', async () => {
    const h = await bearer(await createUser());
    expect(await state(h)).toEqual({ status: 'none', application: null });
    expect((await (await call('GET', '/me', { headers: h })).json<{ teacher_application: State }>()).teacher_application.status).toBe(
      'none',
    );
  });

  it('validates the body: school_id present (null allowed), known school', async () => {
    const h = await bearer(await createUser());
    expect((await call('POST', '/me/teacher-application', { headers: h, body: {} })).status).toBe(400);
    const unknown = await apply(h, crypto.randomUUID());
    expect(unknown.status).toBe(400);
    expect(await unknown.json()).toMatchObject({ error: { fields: { school_id: 'schools.validation.unknown' } } });
    const ok = await apply(h, null);
    expect(ok.status).toBe(201);
    expect((await ok.json<State>()).application).toMatchObject({ school: null, status: 'pending' });
  });

  it("an older app's unit / title and note are accepted and dropped, never stored or returned", async () => {
    const h = await bearer(await createUser());
    const res = await apply(h, null, { unit_title: '資工系 講師', note: 'x'.repeat(600) });
    expect(res.status, await res.clone().text()).toBe(201);
    const s = await res.json<State>();
    expect(s.status).toBe('pending');
    expect(s.application).not.toHaveProperty('unit_title');
    expect(s.application).not.toHaveProperty('note');
    const cols = await d1
      .prepare(
        `SELECT column_name AS name FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'teacher_applications'`,
      )
      .all<{ name: string }>();
    const names = cols.results.map((c) => c.name);
    expect(names).not.toContain('unit_title');
    expect(names).not.toContain('note');
  });

  it('teachers get 409, global ta / admin 403', async () => {
    const t = await apply(await bearer(await createUser({ role: 'teacher' })));
    expect(t.status).toBe(409);
    expect(await errCode(t)).toBe('users.errAlreadyTeacher');
    for (const r of ['ta', 'admin'] as const) expect((await apply(await bearer(await createUser({ role: r })))).status).toBe(403);
  });

  it('withdraws (audited) and may apply again; withdrawing nothing is 404', async () => {
    const { h, appId } = await applicant();
    const res = await call('DELETE', '/me/teacher-application', { headers: h });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ status: 'none', application: { id: appId, status: 'withdrawn', closed_via: 'self' } });
    expect(await auditCount('teacher_application.withdraw', appId)).toBe(1);
    expect((await call('DELETE', '/me/teacher-application', { headers: h })).status).toBe(404);
    expect((await apply(h)).status).toBe(201);
    expect((await state(h)).status).toBe('pending');
  });

  it('the push for the result can be switched off in notify_prefs', async () => {
    const h = await bearer(await createUser());
    const me = await (
      await call('PATCH', '/me', { headers: h, body: { notify_prefs: { teacher_application: false } } })
    ).json<{ notify_prefs: Record<string, boolean> }>();
    expect(me.notify_prefs).toEqual({
      announcement: true,
      activity_open: true,
      exam_makeup: true,
      teacher_application: false,
      study_reminder: false,
      score_change: true,
    });
  });
});

describe('review', () => {
  const pushEnv = () => {
    const q = fakeQueue();
    return { q, e: testEnv({ FCM_SERVICE_ACCOUNT: '{}', UNICOU_PUSH_QUEUE: q.queue }) };
  };

  it('approve: the student is a teacher on the very next request with the same token, notified by push', async () => {
    const admin = await bearer(await createUser({ role: 'admin' }));
    const { u, h, appId } = await applicant();
    const { q, e } = pushEnv();
    const res = await call('POST', `/admin/teacher-applications/${appId}/approve`, { headers: admin, env: e });
    expect(res.status, await res.clone().text()).toBe(200);
    expect(await res.json()).toMatchObject({ id: appId, status: 'approved', closed_via: 'admin', promoted: true, user: { id: u.id } });
    expect(await role(u.id)).toBe('teacher');
    // Same access token: auth re-reads the role, so the new teacher creates a course right away.
    expect((await call('POST', '/courses', { body: { title: 'New course' }, headers: h })).status).toBe(201);
    expect((await state(h)).status).toBe('approved');
    expect(await auditCount('teacher_application.approve', appId)).toBe(1);
    const sent = pushItems(q.sent);
    expect(sent).toHaveLength(1);
    expect(sent[0]).toMatchObject({ kind: 'deliver', event: 'teacher_application', user_id: u.id, ref_id: appId, status: 'approved' });
    expect(sent[0]?.course_id).toBeUndefined();
    // Closed: neither approve nor reject again.
    const again = await call('POST', `/admin/teacher-applications/${appId}/approve`, { headers: admin });
    expect(again.status).toBe(409);
    expect(await errCode(again)).toBe('admin.errApplicationClosed');
  });

  it('reject needs a reason the applicant sees; they may fix it and apply again', async () => {
    const admin = await bearer(await createUser({ role: 'admin' }));
    const { u, h, appId } = await applicant();
    const { q, e } = pushEnv();
    expect((await call('POST', `/admin/teacher-applications/${appId}/reject`, { headers: admin, body: {} })).status).toBe(400);
    expect((await call('POST', `/admin/teacher-applications/${appId}/reject`, { headers: admin, body: { reason: ' ' } })).status).toBe(400);
    const res = await call('POST', `/admin/teacher-applications/${appId}/reject`, {
      headers: admin,
      body: { reason: '請填寫完整單位名稱' },
      env: e,
    });
    expect(res.status).toBe(200);
    expect(await role(u.id)).toBe('student');
    expect(await state(h)).toMatchObject({ status: 'rejected', application: { reject_reason: '請填寫完整單位名稱' } });
    expect(await auditCount('teacher_application.reject', appId)).toBe(1);
    expect(pushItems(q.sent)[0]).toMatchObject({ event: 'teacher_application', status: 'rejected' });
    expect((await apply(h, null)).status).toBe(201);
    expect((await state(h)).status).toBe('pending');
  });

  it('no push when the applicant turned it off', async () => {
    const admin = await bearer(await createUser({ role: 'admin' }));
    const { h, appId } = await applicant();
    await call('PATCH', '/me', { headers: h, body: { notify_prefs: { teacher_application: false } } });
    const { q, e } = pushEnv();
    expect((await call('POST', `/admin/teacher-applications/${appId}/approve`, { headers: admin, env: e })).status).toBe(200);
    expect(q.sent).toHaveLength(0);
  });

  it('approval and rejection never change the account school', async () => {
    const admin = await bearer(await createUser({ role: 'admin' }));
    const named = await createSchool('核准大學');
    const own = await createSchool('原本大學');
    const schoolOf = async (id: string) =>
      (await d1.prepare(`SELECT school_id FROM users WHERE id = ?`).bind(id).first<{ school_id: string | null }>())?.school_id;

    // A school-less applicant naming a school stays school-less.
    const a = await applicant(named);
    const res = await call('POST', `/admin/teacher-applications/${a.appId}/approve`, { headers: admin });
    expect(await res.json()).toMatchObject({ promoted: true, school: { id: named }, user: { school: null } });
    expect(await schoolOf(a.u.id)).toBeNull();

    // An account with a school keeps its own.
    const b = await applicant(named);
    await d1.prepare(`UPDATE users SET school_id = ? WHERE id = ?`).bind(own, b.u.id).run();
    expect((await call('POST', `/admin/teacher-applications/${b.appId}/approve`, { headers: admin })).status).toBe(200);
    expect(await schoolOf(b.u.id)).toBe(own);

    const d = await applicant(named);
    expect(
      (await call('POST', `/admin/teacher-applications/${d.appId}/reject`, { headers: admin, body: { reason: '資料不足' } })).status,
    ).toBe(200);
    expect(await schoolOf(d.u.id)).toBeNull();
  });

  it('approving someone already made a teacher elsewhere only closes it', async () => {
    const admin = await bearer(await createUser({ role: 'admin' }));
    const { u, appId } = await applicant();
    // Simulates a path that changed the role without closing (none should; this is the guard).
    await d1.prepare(`UPDATE users SET role = 'teacher' WHERE id = ?`).bind(u.id).run();
    const res = await call('POST', `/admin/teacher-applications/${appId}/approve`, { headers: admin });
    expect(await res.json()).toMatchObject({ status: 'approved', promoted: false });
  });

  it('a school admin sees and decides only applications naming their school; the platform sees all', async () => {
    const home = await createSchool();
    const away = await createSchool();
    const sa = await bearer(await createUser({ role: 'admin', adminScope: 'school', schoolId: home }));
    const platform = await bearer(await createUser({ role: 'admin' }));
    const mine = await applicant(home);
    const theirs = await applicant(away);
    const noSchool = await applicant(null);

    const list = await (await call('GET', '/admin/teacher-applications?limit=100', { headers: sa })).json<{ results: { id: string }[] }>();
    const ids = list.results.map((r) => r.id);
    expect(ids).toContain(mine.appId);
    expect(ids).not.toContain(theirs.appId);
    expect(ids).not.toContain(noSchool.appId);
    expect((await call('GET', `/admin/teacher-applications?school_id=${away}`, { headers: sa })).status).toBe(403);
    expect((await call('GET', '/admin/teacher-applications?no_school=true', { headers: sa })).status).toBe(403);
    const other = await call('POST', `/admin/teacher-applications/${theirs.appId}/approve`, { headers: sa });
    expect(other.status).toBe(404);
    expect(
      (await call('POST', `/admin/teacher-applications/${noSchool.appId}/reject`, { headers: sa, body: { reason: 'x' } })).status,
    ).toBe(404);
    expect(await role(theirs.u.id)).toBe('student');

    const overview = await (await call('GET', '/admin/overview', { headers: sa })).json<{ pending_teachers: number }>();
    expect(overview).toMatchObject({ pending_teachers: 1, open_reports: null }); // reports are for platform admins (SDD §22.63)
    expect((await call('POST', `/admin/teacher-applications/${mine.appId}/approve`, { headers: sa })).status).toBe(200);
    expect((await (await call('GET', '/admin/overview', { headers: sa })).json<{ pending_teachers: number }>()).pending_teachers).toBe(0);

    const queue = await (
      await call('GET', '/admin/teacher-applications?no_school=true&limit=100', { headers: platform })
    ).json<{ results: { id: string; school: unknown; user: { email: string; display_name: string } }[] }>();
    expect(queue.results.map((r) => r.id)).toContain(noSchool.appId);
    // The reviewer sees the account's own name and email, and nothing the applicant typed in.
    const row = queue.results.find((r) => r.id === noSchool.appId);
    expect(row?.user).toMatchObject({ email: noSchool.u.email, display_name: `User ${noSchool.u.id.slice(-4)}` });
    expect(row).not.toHaveProperty('unit_title');
    expect(row).not.toHaveProperty('note');
    expect(queue.results.every((r) => r.school === null)).toBe(true);
    const away1 = await (
      await call('GET', `/admin/teacher-applications?school_id=${away}`, { headers: platform })
    ).json<{ results: { id: string }[] }>();
    expect(away1.results.map((r) => r.id)).toEqual([theirs.appId]);
    const approved = await (
      await call('GET', `/admin/teacher-applications?status=approved&school_id=${home}`, { headers: platform })
    ).json<{ results: { id: string; reviewed_by: { id: string } | null }[] }>();
    expect(approved.results.map((r) => r.id)).toEqual([mine.appId]);
    expect(approved.results[0]?.reviewed_by).not.toBeNull();
  });

  it('needs a recent sign-in', async () => {
    const a = await createUser({ role: 'admin' });
    const { appId } = await applicant();
    const stale = await bearer(a, { authTime: Math.floor(Date.now() / 1000) - 3 * 3600 });
    const res = await call('POST', `/admin/teacher-applications/${appId}/approve`, { headers: stale });
    expect(await errCode(res)).toBe('auth.errRecentSignInRequired');
  });

  it('deleting a school moves its applications to the platform queue', async () => {
    const platform = await bearer(await createUser({ role: 'admin' }));
    const school = await createSchool();
    const { appId } = await applicant(school);
    expect((await call('DELETE', `/admin/schools/${school}`, { headers: platform })).status).toBe(204);
    const row = await d1.prepare(`SELECT school_id FROM teacher_applications WHERE id = ?`).bind(appId).first();
    expect(row).toEqual({ school_id: null });
  });
});

describe('trusted sources and account changes close the pending application', () => {
  it('school sign-in calling the person staff makes a teacher and closes it (sso)', async () => {
    const school = await createSchool();
    const { u, appId } = await applicant(school);
    await resolveProviderAccount(
      testEnv(),
      {
        provider: 'school',
        subject: `${school}:${u.id}`,
        email: u.email,
        displayName: 'Staff',
        linkByEmail: true,
        school: { schoolId: school, teacher: true, studentNo: null },
      },
      true,
    );
    expect(await role(u.id)).toBe('teacher');
    expect(await appRow(appId)).toMatchObject({ status: 'approved', closed_via: 'sso' });
    expect(await auditCount('teacher_application.close', appId)).toBe(1);
  });

  it('school sign-in as a student leaves it pending', async () => {
    const school = await createSchool();
    const { u, appId } = await applicant(school);
    await resolveProviderAccount(
      testEnv(),
      {
        provider: 'school',
        subject: `${school}:${u.id}`,
        email: u.email,
        displayName: 'Student',
        linkByEmail: true,
        school: { schoolId: school, teacher: false, studentNo: 'S1' },
      },
      true,
    );
    expect(await role(u.id)).toBe('student');
    expect(await appRow(appId)).toMatchObject({ status: 'pending' });
  });

  it('the school roster naming them a teacher (roster)', async () => {
    const school = await createSchool();
    const sa = await bearer(await createUser({ role: 'admin', adminScope: 'school', schoolId: school }));
    const { u, appId } = await applicant(school);
    const res = await call('POST', `/admin/schools/${school}/roster-sync`, {
      headers: sa,
      body: { term: '1151', rows: [{ course_code: 'CS101', course_title: '程式設計', role: 'teacher', email: u.email }] },
    });
    expect(res.status, await res.clone().text()).toBe(200);
    expect(await role(u.id)).toBe('teacher');
    expect(await appRow(appId)).toMatchObject({ status: 'approved', closed_via: 'roster' });
  });

  it('an admin setting the role (admin) or banning (ban)', async () => {
    const admin = await bearer(await createUser({ role: 'admin' }));
    const upd = async (id: string) =>
      (await d1.prepare(`SELECT updated_at FROM users WHERE id = ?`).bind(id).first<{ updated_at: number }>())?.updated_at;

    const p1 = await applicant();
    const r1 = await call('PATCH', `/admin/users/${p1.u.id}`, {
      headers: admin,
      body: { expected_updated_at: await upd(p1.u.id), role: 'teacher' },
    });
    expect(r1.status).toBe(200);
    expect(await appRow(p1.appId)).toMatchObject({ status: 'approved', closed_via: 'admin' });
    // Set back to student: the old approval no longer counts, so the App offers to apply again.
    await call('PATCH', `/admin/users/${p1.u.id}`, { headers: admin, body: { expected_updated_at: await upd(p1.u.id), role: 'student' } });
    expect((await state(p1.h)).status).toBe('none');
    expect((await apply(p1.h)).status).toBe(201);

    const p2 = await applicant();
    await call('PATCH', `/admin/users/${p2.u.id}`, { headers: admin, body: { expected_updated_at: await upd(p2.u.id), is_banned: true } });
    expect(await appRow(p2.appId)).toMatchObject({ status: 'withdrawn', closed_via: 'ban' });
    expect(await role(p2.u.id)).toBe('student');
  });

  it('deleting the account (delete)', async () => {
    const { u, h, appId } = await applicant();
    expect((await call('DELETE', '/me', { headers: h })).status).toBe(204);
    expect(await appRow(appId)).toMatchObject({ status: 'withdrawn', closed_via: 'delete', user_id: u.id });
  });
});

describe('account merge', () => {
  // Merging belongs to UniAuth now (no in-app merge endpoint): its account.merged event moves the other
  // account into this one (from = other, to = me), and UniCou acknowledges the merge back to UniAuth.
  async function merge(me: { id: string }, other: { id: string }) {
    const eventId = crypto.randomUUID();
    const requestId = `req-${eventId}`;
    const acks: unknown[] = [];
    const ackMerge = (input: unknown) => {
      acks.push(input);
      return Promise.resolve({ ok: true as const, data: { status: 'done' } });
    };
    const acked: string[] = [];
    const batch = {
      queue: 'uniauth-events-unicou',
      messages: [
        {
          body: { type: 'account.merged', eventId, at: Date.now(), requestId, fromUserId: other.id, toUserId: me.id },
          id: `m-${eventId}`,
          attempts: 1,
          ack: () => acked.push(eventId),
          retry: () => {
            throw new Error('merge event was retried');
          },
        },
      ],
    } as unknown as MessageBatch;
    await handleUniAuthEvents(batch, testEnv({ UNICOU_AUTH: { ackMerge } as unknown as UniAuthRpc }));
    expect(acked).toEqual([eventId]);
    expect(acks).toEqual([{ requestId, ok: true }]);
  }

  it('a teacher on the other side makes a teacher; the pending application closes', async () => {
    const { u: me, appId } = await applicant();
    const other = await createUser({ role: 'teacher' });
    await merge(me, other);
    expect(await role(me.id)).toBe('teacher');
    expect(await appRow(appId)).toMatchObject({ status: 'approved', closed_via: 'merge' });
  });

  it('a global TA merging a teacher account becomes a teacher', async () => {
    const me = await createUser({ role: 'ta' });
    await merge(me, await createUser({ role: 'teacher' }));
    expect(await role(me.id)).toBe('teacher');
  });

  it('both pending: this account keeps its own, the other one is withdrawn and moved here', async () => {
    const mine = await applicant();
    const theirs = await applicant();
    await merge(mine.u, theirs.u);
    expect(await role(mine.u.id)).toBe('student');
    expect(await appRow(mine.appId)).toMatchObject({ status: 'pending' });
    expect(await appRow(theirs.appId)).toMatchObject({ status: 'withdrawn', closed_via: 'merge', user_id: mine.u.id });
  });

  it('only the other one pending: it moves here and stays pending', async () => {
    const me = await createUser();
    const theirs = await applicant();
    await merge(me, theirs.u);
    expect(await appRow(theirs.appId)).toMatchObject({ status: 'pending', user_id: me.id });
    expect((await state(await bearer(me))).status).toBe('pending');
  });
});

describe('push content', () => {
  it('account-level: no course, string values only, opens /me, never the reason', () => {
    for (const status of ['approved', 'rejected'] as const) {
      const c = pushContent({
        dedupe_key: `push:teacher_application:a1:${status}:u1`,
        event: 'teacher_application',
        user_id: 'u1',
        ref_id: 'a1',
        locale: 'zh-TW',
        course_title: '',
        ref_title: '',
        status,
      });
      expect(c.data).toEqual({ v: '1', type: 'teacher_application', application_id: 'a1', status, route: '/me' });
      expect(Object.values(c.data).every((v) => typeof v === 'string')).toBe(true);
      expect(c.title).toBe('UniCou');
      expect(c.body).toContain(status === 'approved' ? '已通過' : '未通過');
    }
  });
});

describe('self-service (TEACHER_REVIEW=0)', () => {
  it('applying makes the student a teacher at once, with no review and an audit entry', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const e = testEnv({ TEACHER_REVIEW: '0' });
    const res = await call('POST', '/me/teacher-application', { headers: h, body: body(null), env: e });
    expect(res.status, await res.clone().text()).toBeLessThan(300);
    expect(await role(u.id)).toBe('teacher');
    expect((await call('POST', '/courses', { body: { title: 'Mine' }, headers: h })).status).toBe(201);
    const row = await d1
      .prepare(`SELECT status, closed_via FROM teacher_applications WHERE user_id = ?`)
      .bind(u.id)
      .first<{ status: string; closed_via: string }>();
    expect(row).toEqual({ status: 'approved', closed_via: 'self' });
    expect(
      (
        await d1
          .prepare(`SELECT count(*) AS n FROM audit_events WHERE action = 'teacher.self_service' AND target_id = ?`)
          .bind(u.id)
          .first<{ n: number }>()
      )?.n,
    ).toBe(1);
  });

  it('the default stays reviewed: the applicant waits as a student', async () => {
    const u = await createUser();
    await call('POST', '/me/teacher-application', { headers: await bearer(u), body: body(null) });
    expect(await role(u.id)).toBe('student');
  });
});

describe('self-made teachers who are not proven yet (SDD §22.108)', () => {
  const unproven = (id: string) =>
    d1
      .prepare('SELECT since, notified_at FROM self_teachers WHERE user_id = ?')
      .bind(id)
      .first<{ since: number; notified_at: number | null }>();
  /** Somebody who made themselves a teacher, and has been told that it ends. */
  async function selfMade(o: Parameters<typeof createUser>[0] = {}, since = 1000) {
    const u = await createUser({ role: 'teacher', ...o });
    await d1.prepare('INSERT INTO self_teachers (user_id, since, notified_at) VALUES (?, ?, 2000)').bind(u.id, since).run();
    return u;
  }
  const patch = async (id: string, change: Record<string, unknown>) => {
    const at = await d1.prepare('SELECT updated_at FROM users WHERE id = ?').bind(id).first<{ updated_at: number }>();
    return call('PATCH', `/admin/users/${id}`, {
      headers: await bearer(await createUser({ role: 'admin' })),
      body: { expected_updated_at: at?.updated_at, ...change },
    });
  };

  it('the own claim is remembered with its time; a leftover row starts over', async () => {
    const u = await createUser();
    await d1.prepare('INSERT INTO self_teachers (user_id, since, notified_at) VALUES (?, 1, 2)').bind(u.id).run();
    const t = Date.now();
    await call('POST', '/me/teacher-application', { headers: await bearer(u), body: body(null), env: testEnv({ TEACHER_REVIEW: '0' }) });
    const row = await unproven(u.id);
    expect(row?.since).toBeGreaterThanOrEqual(t);
    expect(row?.notified_at).toBeNull();
  });

  it('a reviewed teacher has nothing to prove, also one who had made themselves a teacher', async () => {
    const admin = await bearer(await createUser({ role: 'admin' }));
    const a = await applicant();
    await call('POST', `/admin/teacher-applications/${a.appId}/approve`, { headers: admin });
    expect([await role(a.u.id), await unproven(a.u.id)]).toEqual(['teacher', null]);

    const b = await applicant();
    await d1.prepare(`UPDATE users SET role = 'teacher' WHERE id = ?`).bind(b.u.id).run();
    await d1.prepare('INSERT INTO self_teachers (user_id, since) VALUES (?, 1)').bind(b.u.id).run();
    await call('POST', `/admin/teacher-applications/${b.appId}/approve`, { headers: admin });
    expect(await unproven(b.u.id)).toBeNull();
  });

  it('school sign-in confirms them when it calls them staff, and not otherwise', async () => {
    const school = await createSchool();
    const u = await selfMade();
    const signIn = (teacher: boolean) =>
      resolveProviderAccount(
        testEnv(),
        {
          provider: 'school',
          subject: `${school}:${u.id}`,
          email: u.email,
          displayName: 'X',
          linkByEmail: true,
          school: { schoolId: school, teacher, studentNo: null },
        },
        true,
      );
    await signIn(false);
    expect(await unproven(u.id)).not.toBeNull();
    await signIn(true);
    expect([await role(u.id), await unproven(u.id)]).toEqual(['teacher', null]);
  });

  it('the school roster confirms them as a teacher, not as an assistant', async () => {
    const school = await createSchool();
    const sa = await bearer(await createUser({ role: 'admin', adminScope: 'school', schoolId: school }));
    const [teacher, ta, student] = [await selfMade(), await selfMade(), await createUser()];
    const row = (r: string, email: string) => ({ course_code: 'CS1', course_title: 'X', role: r, email });
    const lead = await createUser({ role: 'teacher' });
    const res = await call('POST', `/admin/schools/${school}/roster-sync`, {
      headers: sa,
      body: {
        term: '1151',
        rows: [row('teacher', lead.email), row('teacher', teacher.email), row('teacher', student.email), row('ta', ta.email)],
      },
    });
    expect(res.status, await res.clone().text()).toBe(200);
    expect([await role(student.id), await unproven(teacher.id), await unproven(student.id)]).toEqual(['teacher', null, null]);
    expect(await unproven(ta.id)).not.toBeNull();
  });

  it.each(['teacher', 'student', 'ta'])('an admin setting the role to %s decides it', async (to) => {
    const u = await selfMade();
    expect((await patch(u.id, { role: to })).status).toBe(200);
    expect([await role(u.id), await unproven(u.id)]).toEqual([to, null]);
  });

  it('an admin changing something else, or refused for a stale version, does not', async () => {
    const u = await selfMade();
    expect((await patch(u.id, { is_banned: true })).status).toBe(200);
    expect(await unproven(u.id)).not.toBeNull();
    const v = await selfMade();
    expect((await patch(v.id, { role: 'teacher', expected_updated_at: 5 })).status).toBe(409);
    expect(await unproven(v.id)).not.toBeNull();
  });

  it('deleting the account forgets it', async () => {
    const u = await selfMade();
    expect((await call('DELETE', '/me', { headers: await bearer(u) })).status).toBe(204);
    expect(await unproven(u.id)).toBeNull();
  });

  describe('account merge', () => {
    const kept = async (me: { id: string }, other: { id: string }) => {
      await mergeData(testEnv(), me.id, other.id, {});
      expect(await unproven(other.id)).toBeNull();
      return [await role(me.id), await unproven(me.id)];
    };

    it('a teacher only through the other, self-made account: the time moves along, the notice does not', async () => {
      expect(await kept(await createUser(), await selfMade())).toEqual(['teacher', { since: 1000, notified_at: null }]);
    });

    it('a global TA has nothing to prove: going back to student would take what an admin gave', async () => {
      expect(await kept(await createUser({ role: 'ta' }), await selfMade())).toEqual(['teacher', null]);
    });

    it('a confirmed teacher on either side leaves nothing to prove', async () => {
      const confirmed = () => createUser({ role: 'teacher' });
      expect(await kept(await confirmed(), await selfMade())).toEqual(['teacher', null]);
      expect(await kept(await selfMade(), await confirmed())).toEqual(['teacher', null]);
      expect(await kept(await createUser(), await confirmed())).toEqual(['teacher', null]);
    });

    it('both self-made: this account keeps its own time and notice', async () => {
      expect(await kept(await selfMade(), await selfMade({}, 5))).toEqual(['teacher', { since: 1000, notified_at: 2000 }]);
    });

    it('a student merged into a self-made teacher proves nothing', async () => {
      expect(await kept(await selfMade(), await createUser())).toEqual(['teacher', { since: 1000, notified_at: 2000 }]);
    });

    it('an admin has nothing to prove', async () => {
      expect(await kept(await createUser({ role: 'admin' }), await selfMade())).toEqual(['admin', null]);
    });
  });
});
