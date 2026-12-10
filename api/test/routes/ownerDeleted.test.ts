/** The primary teacher deletes their CycleUni account (SDD §22.39): courses are archived until an admin names a new one. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { handleUniAuthEvents } from '../../src/queues/uniauthEvents';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';

async function deleteAtAccountCentre(userId: string): Promise<boolean> {
  let acked = false;
  await handleUniAuthEvents(
    {
      queue: 'uniauth-events-unicou',
      messages: [
        {
          body: { type: 'account.deleted', userId, eventId: crypto.randomUUID(), at: Date.now() },
          ack: () => (acked = true),
          retry: () => 0,
        },
      ],
    } as unknown as MessageBatch,
    env,
  );
  return acked;
}

async function setup() {
  const teacher = await createUser({ role: 'teacher' });
  const co = await createUser({ role: 'teacher' });
  const student = await createUser();
  const cid = await createCourse(teacher, { joinCode: null });
  await env.UNICOU_DB.prepare(
    "INSERT INTO course_members (course_id, user_id, course_role, joined_via, created_at) VALUES (?, ?, 'owner', 'invite', 1)",
  )
    .bind(cid, co.id)
    .run();
  await addMember(cid, student, 'student', 1);
  return { teacher, co, student, cid };
}
const course = (cid: string) =>
  env.UNICOU_DB.prepare('SELECT owner_id, archived_at, owner_deleted_at, deleted_at FROM courses WHERE id = ?')
    .bind(cid)
    .first<{ owner_id: string; archived_at: number | null; owner_deleted_at: number | null; deleted_at: number | null }>();
const assign = async (cid: string, admin: TestUser, email: string) =>
  call('POST', `/admin/courses/${cid}/teacher`, { body: { email }, headers: await bearer(admin) });

describe('the primary teacher deletes their account', () => {
  it('archives the course without handing it to the co-teacher, and anonymises the teacher', async () => {
    const { teacher, student, cid, co } = await setup();
    const shown = await call('PUT', `/courses/${cid}/grade-scheme`, {
      body: {
        rev: 0,
        weights: { attendance: 100, answer_rate: 0, correct_rate: 0, exam: 0, homework: 0, peer: 0 },
        attendance: { late_credit: 50, leave_credit: null },
        visible_to_students: true,
      },
      headers: await bearer(teacher),
    });
    expect(shown.status).toBe(200);
    expect(await deleteAtAccountCentre(teacher.id)).toBe(true);
    const c = await course(cid);
    expect(c).toMatchObject({ owner_id: teacher.id, deleted_at: null });
    expect(c?.archived_at).not.toBeNull();
    expect(c?.owner_deleted_at).not.toBeNull();
    const row = await env.UNICOU_DB.prepare('SELECT deleted_at FROM users WHERE id = ?').bind(teacher.id).first();
    expect(row?.deleted_at).not.toBeNull();

    // Students still read the course and their own grade.
    expect((await call('GET', `/courses/${cid}`, { headers: await bearer(student) })).status).toBe(200);
    expect((await call('GET', `/courses/${cid}/me/grade`, { headers: await bearer(student) })).status).toBe(200);
    // The co-teacher cannot reopen it.
    const res = await call('POST', `/courses/${cid}/unarchive`, { headers: await bearer(co) });
    expect(res.status).toBe(409);
    expect(await errCode(res)).toBe('courses.errOwnerDeleted');
  });

  it('a platform admin assigns a new teacher, who can then reopen the course', async () => {
    const { teacher, cid } = await setup();
    await deleteAtAccountCentre(teacher.id);
    const admin = await createUser({ role: 'admin' });
    const next = await createUser({ role: 'teacher' });
    expect(await (await call('GET', `/admin/courses/${cid}`, { headers: await bearer(admin) })).json()).toMatchObject({
      owner: { deleted: true },
    });
    const reopen = await call('PATCH', `/admin/courses/${cid}`, { body: { archived: false }, headers: await bearer(admin) });
    expect(await errCode(reopen)).toBe('courses.errOwnerDeleted');

    const res = await assign(cid, admin, next.email);
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ owner: { id: next.id, deleted: false }, archived: true });
    expect((await call('POST', `/courses/${cid}/unarchive`, { headers: await bearer(next) })).status).toBe(200);
    expect(await course(cid)).toMatchObject({ owner_id: next.id, archived_at: null, owner_deleted_at: null });
  });

  it('promotes the co-teacher when the admin picks them', async () => {
    const { teacher, co, cid } = await setup();
    await deleteAtAccountCentre(teacher.id);
    const res = await assign(cid, await createUser({ role: 'admin' }), co.email);
    expect(res.status).toBe(200);
    expect(await course(cid)).toMatchObject({ owner_id: co.id });
  });

  it('refuses a student of the course, a non-teacher, an unknown address, and a course that has its teacher', async () => {
    const { teacher, student, cid } = await setup();
    const admin = await createUser({ role: 'admin' });
    const other = await createUser({ role: 'teacher' });
    expect(await errCode(await assign(cid, admin, other.email))).toBe('courses.errOwnerActive');
    await deleteAtAccountCentre(teacher.id);
    expect(await errCode(await assign(cid, admin, 'nobody@example.edu'))).toBe('teachers.errNoAccount');
    expect(await errCode(await assign(cid, admin, student.email))).toBe('teachers.errNotTeacher');
    await env.UNICOU_DB.prepare("UPDATE users SET role = 'teacher' WHERE id = ?").bind(student.id).run();
    expect(await errCode(await assign(cid, admin, student.email))).toBe('tas.errNotEligible');
  });
});
