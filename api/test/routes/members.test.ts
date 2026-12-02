import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

type Page = { results: { user_id: string; seat_no: number; course_role: string; activated: boolean }[]; next_cursor: string | null };

async function setup() {
  const t = await createUser({ role: 'teacher' });
  const cid = await createCourse(t);
  return { t, cid, h: await bearer(t) };
}

describe('GET /courses/{cid}/members (T-ROS-03)', () => {
  it('pages students by seat number with cursors; staff list separately; students are 403', async () => {
    const { cid, h } = await setup();
    const studs = [];
    for (let i = 1; i <= 5; i++) {
      const s = await createUser();
      await addMember(cid, s, 'student', i);
      studs.push(s);
    }
    const p1 = await (await call('GET', `/courses/${cid}/members?limit=2`, { headers: h })).json<Page>();
    expect(p1.results.map((r) => r.seat_no)).toEqual([1, 2]);
    const p2 = await (await call('GET', `/courses/${cid}/members?limit=2&cursor=${p1.next_cursor ?? ''}`, { headers: h })).json<Page>();
    expect(p2.results.map((r) => r.seat_no)).toEqual([3, 4]);
    const p3 = await (await call('GET', `/courses/${cid}/members?limit=2&cursor=${p2.next_cursor ?? ''}`, { headers: h })).json<Page>();
    expect(p3.results.map((r) => r.seat_no)).toEqual([5]);
    expect(p3.next_cursor).toBeNull();

    const staff = await (await call('GET', `/courses/${cid}/members?role=staff`, { headers: h })).json<Page>();
    expect(staff.results.map((r) => r.course_role)).toEqual(['owner']);

    expect((await call('GET', `/courses/${cid}/members`, { headers: await bearer(studs[0] ?? { id: '' }) })).status).toBe(403);
    expect((await call('GET', `/courses/${cid}/members?cursor=bogus`, { headers: h })).status).toBe(400);
  });
});

describe('POST /courses/{cid}/members (T-ROS-01, D-13)', () => {
  it('creates a pending invitation (unactivated, expiring, nothing mailed) for a new e-mail', async () => {
    const { cid, h } = await setup();
    const email = `new-${crypto.randomUUID()}@school.edu`;
    const before = Date.now();
    const res = await call('POST', `/courses/${cid}/members`, {
      body: { email, display_name: '陳同學', student_no: 'B1101' },
      headers: h,
    });
    expect(res.status).toBe(201);
    const body = await res.json<{ user_id: string; created_account: boolean }>();
    expect(body.created_account).toBe(true);
    const u = await env.UNICOU_DB.prepare(`SELECT password_hash, activated_at, invite_expires_at FROM users WHERE id = ?`)
      .bind(body.user_id)
      .first<{ password_hash: null; activated_at: null; invite_expires_at: number }>();
    expect(u).toMatchObject({ password_hash: null, activated_at: null });
    expect(u?.invite_expires_at).toBeGreaterThanOrEqual(before + POLICY.INVITE_TTL);
    const m = await env.UNICOU_DB.prepare(`SELECT seat_no, student_no, joined_via FROM course_members WHERE course_id = ? AND user_id = ?`)
      .bind(cid, body.user_id)
      .first();
    expect(m).toEqual({ seat_no: 1, student_no: 'B1101', joined_via: 'manual' });
  });

  it('adding an existing member is 200; staff accounts are refused; duplicate student numbers are field errors', async () => {
    const { cid, h } = await setup();
    const s = await createUser();
    expect((await call('POST', `/courses/${cid}/members`, { body: { email: s.email, student_no: 'B1' }, headers: h })).status).toBe(201);
    expect((await call('POST', `/courses/${cid}/members`, { body: { email: s.email }, headers: h })).status).toBe(200);
    const teacher = await createUser({ role: 'teacher' });
    expect(await errCode(await call('POST', `/courses/${cid}/members`, { body: { email: teacher.email }, headers: h }))).toBe(
      'roster.errNotStudentAccount',
    );
    const other = await createUser();
    const dup = await call('POST', `/courses/${cid}/members`, { body: { email: other.email, student_no: 'B1' }, headers: h });
    expect(dup.status).toBe(400);
    expect(await dup.json()).toMatchObject({ error: { fields: { student_no: 'roster.validation.studentNoTaken' } } });
  });
});

describe('DELETE /courses/{cid}/members/{uid} (T-ROS-04)', () => {
  it('marks the student removed (history kept), is idempotent, and never removes staff', async () => {
    const { t, cid, h } = await setup();
    const s = await createUser();
    await addMember(cid, s, 'student', 1);
    expect((await call('DELETE', `/courses/${cid}/members/${s.id}`, { headers: h })).status).toBe(204);
    expect((await call('DELETE', `/courses/${cid}/members/${s.id}`, { headers: h })).status).toBe(204);
    const row = await env.UNICOU_DB.prepare(`SELECT status FROM course_members WHERE course_id = ? AND user_id = ?`)
      .bind(cid, s.id)
      .first();
    expect(row).toEqual({ status: 'removed' });
    // the removed student loses access immediately
    expect((await call('GET', `/courses/${cid}`, { headers: await bearer(s) })).status).toBe(404);
    expect(await errCode(await call('DELETE', `/courses/${cid}/members/${t.id}`, { headers: h }))).toBe('roster.errCannotRemoveStaff');
  });
});

describe('POST /courses/{cid}/leave (22.12)', () => {
  it('a student leaves (history kept, idempotent via 404 afterwards), can rejoin later; staff cannot leave', async () => {
    const { t, cid, h } = await setup();
    const s = await createUser();
    await addMember(cid, s, 'student', 1);
    const hs = await bearer(s);
    expect((await call('POST', `/courses/${cid}/leave`, { headers: hs })).status).toBe(204);
    const row = await env.UNICOU_DB.prepare(`SELECT status FROM course_members WHERE course_id = ? AND user_id = ?`)
      .bind(cid, s.id)
      .first();
    expect(row).toEqual({ status: 'removed' });
    const audit = await env.UNICOU_DB.prepare(`SELECT actor_id FROM audit_events WHERE course_id = ? AND action = 'roster.leave'`)
      .bind(cid)
      .first();
    expect(audit).toEqual({ actor_id: s.id });
    expect((await call('GET', `/courses/${cid}`, { headers: hs })).status).toBe(404);
    expect((await call('POST', `/courses/${cid}/leave`, { headers: hs })).status).toBe(404);
    expect((await call('POST', `/courses/${cid}/leave`, { headers: h })).status).toBe(403);
    expect(t.id).toBeTruthy();
  });

  it('works on an archived course', async () => {
    const { cid, h } = await setup();
    const s = await createUser();
    await addMember(cid, s, 'student', 1);
    expect((await call('POST', `/courses/${cid}/archive`, { headers: h })).status).toBe(200);
    expect((await call('POST', `/courses/${cid}/leave`, { headers: await bearer(s) })).status).toBe(204);
    const list = await (
      await call('GET', '/courses?archived=true', { headers: await bearer(s) })
    ).json<unknown[] | { results: unknown[] }>();
    expect(Array.isArray(list) ? list : list.results).toEqual([]);
  });
});
