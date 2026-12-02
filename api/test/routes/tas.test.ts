/** T-AUTH-02 (D-11): owner invites / removes TAs by e-mail; global `ta` accounts; staff access follows at once. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

async function setup() {
  const owner = await createUser({ role: 'teacher' });
  const cid = await createCourse(owner, { joinCode: null });
  return { owner, cid, headers: await bearer(owner) };
}

function invite(cid: string, headers: Record<string, string>, body: Record<string, unknown>) {
  return { res: call('POST', `/courses/${cid}/tas`, { headers, body }) };
}

describe('POST /courses/{cid}/tas', () => {
  it('creates a pending global ta account (an invitation, nothing mailed) for an unknown e-mail', async () => {
    const { cid, headers } = await setup();
    const email = `ta-${crypto.randomUUID()}@school.edu`;
    const { res } = invite(cid, headers, { email: email.toUpperCase(), display_name: '助教甲' });
    const r = await res;
    expect(r.status).toBe(201);
    const body = await r.json<{ ta: { user_id: string }; created_account: boolean; already_member: boolean }>();
    expect(body).toMatchObject({
      created_account: true,
      already_member: false,
      ta: { email, display_name: '助教甲', global_role: 'ta', activated: false },
    });
    const row = await env.UNICOU_DB.prepare(
      `SELECT u.role, u.password_hash, u.invite_expires_at > unixepoch('now') * 1000 + 13 * 86400000 AS invite_14d, cm.course_role, cm.joined_via, cm.seat_no FROM users u JOIN course_members cm ON cm.user_id = u.id WHERE u.id = ? AND cm.course_id = ?`,
    )
      .bind(body.ta.user_id, cid)
      .first();
    expect(row).toEqual({ role: 'ta', password_hash: null, invite_14d: 1, course_role: 'ta', joined_via: 'invite', seat_no: null });

    // listed, and inviting again is idempotent (200)
    const list = await (await call('GET', `/courses/${cid}/tas`, { headers })).json<{ results: { user_id: string }[] }>();
    expect(list.results.map((t) => t.user_id)).toEqual([body.ta.user_id]);
    const again = await invite(cid, headers, { email }).res;
    expect(again.status).toBe(200);
    expect(await again.json()).toMatchObject({ already_member: true, created_account: false });
  });

  it('adds an existing teacher and grants staff access immediately (no invitation expiry on an activated account)', async () => {
    const { cid, headers } = await setup();
    const teacher = await createUser({ role: 'teacher' });
    const { res } = invite(cid, headers, { email: teacher.email });
    expect((await res).status).toBe(201);
    const row = await env.UNICOU_DB.prepare(`SELECT invite_expires_at FROM users WHERE id = ?`).bind(teacher.id).first();
    expect(row).toEqual({ invite_expires_at: null });
    const detail = await call('GET', `/courses/${cid}`, { headers: await bearer(teacher) });
    expect(await detail.json()).toMatchObject({ role: 'ta' });
    expect((await call('GET', `/courses/${cid}/members`, { headers: await bearer(teacher) })).status).toBe(200);
  });

  it('refuses student and admin accounts, and the owner themself', async () => {
    const { owner, cid, headers } = await setup();
    const student = await createUser();
    const admin = await createUser({ role: 'admin' });
    expect(await errCode(await invite(cid, headers, { email: student.email }).res)).toBe('tas.errNotEligible');
    expect(await errCode(await invite(cid, headers, { email: admin.email }).res)).toBe('tas.errNotEligible');
    expect(await errCode(await invite(cid, headers, { email: owner.email }).res)).toBe('tas.errIsOwner');
    const bad = await invite(cid, headers, { email: 'not-an-email' }).res;
    expect(await bad.json()).toMatchObject({ error: { fields: { email: 'common.validation.invalidEmail' } } });
  });

  it('is owner only (TAs and students cannot manage TAs)', async () => {
    const { cid } = await setup();
    const ta = await createUser({ role: 'ta' });
    const st = await createUser();
    await addMember(cid, ta, 'ta');
    await addMember(cid, st, 'student', 1);
    for (const u of [ta, st]) {
      const h = await bearer(u);
      expect((await call('GET', `/courses/${cid}/tas`, { headers: h })).status).toBe(403);
      expect((await invite(cid, h, { email: `x-${crypto.randomUUID()}@x.edu` }).res).status).toBe(403);
      expect((await call('DELETE', `/courses/${cid}/tas/${ta.id}`, { headers: h })).status).toBe(403);
    }
  });
});

describe('DELETE /courses/{cid}/tas/{uid}', () => {
  it('removes access at once, is idempotent, and a removed TA can be re-invited', async () => {
    const { cid, headers } = await setup();
    const ta = await createUser({ role: 'ta' });
    await invite(cid, headers, { email: ta.email }).res;
    const taHeaders = await bearer(ta);
    expect((await call('GET', `/courses/${cid}`, { headers: taHeaders })).status).toBe(200);

    expect((await call('DELETE', `/courses/${cid}/tas/${ta.id}`, { headers })).status).toBe(204);
    expect((await call('GET', `/courses/${cid}`, { headers: taHeaders })).status).toBe(404);
    expect((await call('DELETE', `/courses/${cid}/tas/${ta.id}`, { headers })).status).toBe(204);
    const list = await (await call('GET', `/courses/${cid}/tas`, { headers })).json<{ results: unknown[] }>();
    expect(list.results).toEqual([]);

    const back = await invite(cid, headers, { email: ta.email }).res;
    expect(back.status).toBe(201);
    expect((await call('GET', `/courses/${cid}`, { headers: taHeaders })).status).toBe(200);
    const audit = await env.UNICOU_DB.prepare(
      `SELECT action FROM audit_events WHERE course_id = ? AND target_id = ? ORDER BY created_at, id`,
    )
      .bind(cid, ta.id)
      .all<{ action: string }>();
    expect(audit.results.map((r) => r.action)).toEqual(['course.ta_add', 'course.ta_remove', 'course.ta_add']);
  });

  it('404 for users who are not TAs of the course (students cannot be removed here)', async () => {
    const { owner, cid, headers } = await setup();
    const st = await createUser();
    await addMember(cid, st, 'student', 1);
    expect((await call('DELETE', `/courses/${cid}/tas/${st.id}`, { headers })).status).toBe(404);
    expect((await call('DELETE', `/courses/${cid}/tas/${owner.id}`, { headers })).status).toBe(404);
    expect((await call('DELETE', `/courses/${cid}/tas/${crypto.randomUUID()}`, { headers })).status).toBe(404);
  });
});

describe('global ta accounts (SDD §6.6)', () => {
  it('cannot use the student side (join by code)', async () => {
    const owner = await createUser({ role: 'teacher' });
    const code = Array.from({ length: 6 }, () => 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'[Math.floor(Math.random() * 32)]).join('');
    await createCourse(owner, { joinCode: code });
    const ta = await createUser({ role: 'ta' });
    const res = await call('POST', '/courses/join', { headers: await bearer(ta), body: { code } });
    expect(await errCode(res)).toBe('courses.errNotStudentAccount');
  });
});
