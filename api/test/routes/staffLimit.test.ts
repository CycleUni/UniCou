import { d1 } from '../pg';
/** SDD §22.73: at most COURSE_STAFF_MAX teachers and TAs in a course, on every path that adds one. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { mergeData } from '../../src/services/accounts/linking';
import type { SyncRole } from '../../src/services/schools/rosterSync';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createSchool, createUser } from '../helpers/fixtures';
import { applied, at, checked, importer, ok } from '../helpers/imports';

const MAX = POLICY.COURSE_STAFF_MAX;
const run = (q: string, ...args: unknown[]) =>
  d1
    .prepare(q)
    .bind(...args)
    .run();

const staffCount = async (cid: string) =>
  (
    await d1
      .prepare(`SELECT COUNT(*) AS n FROM course_members WHERE course_id = ? AND course_role <> 'student' AND status = 'active'`)
      .bind(cid)
      .first<{ n: number }>()
  )?.n;

/** `n` more staff written straight to the tables (TAs; `activated` false = pending invitations). */
async function fill(cid: string, n: number, activated = true): Promise<void> {
  const tag = crypto.randomUUID().slice(0, 8);
  await run(
    `INSERT INTO users (id, email, display_name, role, activated_at, created_at, updated_at)
     SELECT 'st-' || ? || g, 'st-' || ? || g || '@example.edu', 'Filler', 'ta', ?, 1, 1 FROM generate_series(1, ?::int) g`,
    tag,
    tag,
    activated ? 1 : null,
    n,
  );
  await run(
    `INSERT INTO course_members (course_id, user_id, course_role, joined_via, created_at)
     SELECT ?, 'st-' || ? || g, 'ta', 'invite', 1 FROM generate_series(1, ?::int) g`,
    cid,
    tag,
    n,
  );
}

/** A course that already has `staff` people, its owner included. */
async function courseWith(staff: number, activated = true) {
  const owner = await createUser({ role: 'teacher' });
  const cid = await createCourse(owner, { joinCode: null });
  await fill(cid, staff - 1, activated);
  const headers = await bearer(owner);
  const ta = (email: string) => call('POST', `/courses/${cid}/tas`, { headers, body: { email } });
  const teacher = (email: string) => call('POST', `/courses/${cid}/teachers`, { headers, body: { email } });
  return { owner, cid, headers, ta, teacher };
}

describe('course staff limit', () => {
  it('is 20 and public', () => {
    expect(MAX).toBe(20);
  });

  it('refuses one more TA or teacher, creates no account for them, and takes one again after a removal', async () => {
    const c = await courseWith(MAX - 1);
    const last = await createUser({ role: 'ta' });
    expect((await c.ta(last.email)).status).toBe(201);
    const other = await createUser({ role: 'teacher' });
    const refused = await c.teacher(other.email);
    expect(refused.status).toBe(409);
    expect(await refused.json()).toMatchObject({ error: { code: 'courses.errStaffLimit', max: MAX } });
    expect(await errCode(await c.ta(other.email))).toBe('courses.errStaffLimit');
    const unknown = `new-${crypto.randomUUID()}@example.edu`;
    expect(await errCode(await c.ta(unknown))).toBe('courses.errStaffLimit');
    expect(await d1.prepare('SELECT 1 AS x FROM users WHERE email = ?').bind(unknown).first()).toBeNull();
    const audits = await d1.prepare('SELECT COUNT(*) AS n FROM audit_events WHERE course_id = ?').bind(c.cid).first<{ n: number }>();
    expect(audits?.n).toBe(1);

    expect((await c.ta(last.email)).status).toBe(200); // already a TA: nothing is added
    expect((await call('DELETE', `/courses/${c.cid}/tas/${last.id}`, { headers: c.headers })).status).toBe(204);
    expect((await c.teacher(other.email)).status).toBe(201);
    expect(await errCode(await c.ta(last.email))).toBe('courses.errStaffLimit'); // coming back counts as an addition
    expect(await staffCount(c.cid)).toBe(MAX);
  });

  it('counts pending invitations; accepting one changes nothing', async () => {
    const c = await courseWith(MAX, false);
    const someone = await createUser({ role: 'ta' });
    expect(await errCode(await c.ta(someone.email))).toBe('courses.errStaffLimit');
    await run(`UPDATE users SET activated_at = 1 WHERE id IN (SELECT user_id FROM course_members WHERE course_id = ?)`, c.cid);
    expect(await staffCount(c.cid)).toBe(MAX);
  });

  it('gives the last seat to exactly one of several added at once', async () => {
    const c = await courseWith(MAX - 1);
    const people = await Promise.all(Array.from({ length: 5 }, (_, i) => createUser({ role: i % 2 ? 'ta' : 'teacher' })));
    const res = await Promise.all(people.map((p) => (p.role === 'ta' ? c.ta(p.email) : c.teacher(p.email))));
    expect(res.filter((r) => r.status === 201)).toHaveLength(1);
    for (const r of res.filter((x) => x.status !== 201)) expect(await errCode(r)).toBe('courses.errStaffLimit');
    expect(await staffCount(c.cid)).toBe(MAX);
  });

  it('a course above the limit keeps everyone, still promotes a TA, and only refuses additions', async () => {
    const c = await courseWith(MAX + 4);
    const ta = await createUser({ role: 'teacher' });
    await addMember(c.cid, ta, 'ta');
    expect((await c.teacher(ta.email)).status).toBe(201);
    expect(await staffCount(c.cid)).toBe(MAX + 5);
    const more = await createUser({ role: 'teacher' });
    expect(await errCode(await c.teacher(more.email))).toBe('courses.errStaffLimit');
    // Students are not staff.
    const student = await createUser();
    expect((await call('POST', `/courses/${c.cid}/members`, { headers: c.headers, body: { email: student.email } })).status).toBe(201);
  });

  it('an admin may give a full course a new primary teacher from its staff, or anyone when it has no teacher left', async () => {
    const c = await courseWith(MAX - 1);
    const co = await createUser({ role: 'teacher' });
    await addMember(c.cid, co, 'ta');
    await run(`UPDATE course_members SET course_role = 'owner' WHERE course_id = ? AND user_id = ?`, c.cid, co.id);
    await run(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`, c.cid, c.owner.id);
    await run(`UPDATE courses SET owner_deleted_at = 1, archived_at = 1 WHERE id = ?`, c.cid);
    await fill(c.cid, 1);
    expect(await staffCount(c.cid)).toBe(MAX);
    const h = await bearer(await createUser({ role: 'admin' }));
    const assign = (email: string) => call('POST', `/admin/courses/${c.cid}/teacher`, { headers: h, body: { email } });
    const outsider = await createUser({ role: 'teacher' });
    expect(await errCode(await assign(outsider.email))).toBe('courses.errStaffLimit');
    const kept = await d1.prepare('SELECT owner_id FROM courses WHERE id = ?').bind(c.cid).first<{ owner_id: string }>();
    expect(kept?.owner_id).toBe(c.owner.id);

    await run(`UPDATE course_members SET course_role = 'ta' WHERE course_id = ? AND user_id = ?`, c.cid, co.id);
    expect((await assign(outsider.email)).status).toBe(200);
    // Again without an owner, now to someone on the staff of a course above the limit.
    await run(`UPDATE courses SET owner_deleted_at = 1 WHERE id = ?`, c.cid);
    expect((await assign(co.email)).status).toBe(200);
    expect(await staffCount(c.cid)).toBe(MAX + 1);
  });

  it('the school import reports the staff that do not fit and still imports the rest, teachers first', async () => {
    const schoolId = await createSchool();
    const w = await importer(schoolId);
    const tag = crypto.randomUUID().slice(0, 8);
    const row = (role: SyncRole, name: string) => ({
      course_code: 'S1',
      course_title: 'S1',
      role,
      email: `${name}-${tag}@example.edu`,
    });
    const rows = [
      row('teacher', 'lead'),
      ...Array.from({ length: MAX }, (_, i) => row('ta', `ta${i}`)),
      row('teacher', 'late'),
      row('student', 'pupil'),
    ];
    const run = await checked(w, '1151', rows);
    const listed = await ok<{ people: { email: string; error: string | null }[] }>(w, 'GET', at(w, `/${run.id}/courses/S1`));
    expect(listed.people.filter((p) => p.error !== null).map(({ email, error }) => ({ email, error }))).toEqual(
      [MAX - 2, MAX - 1].map((i) => ({ email: `ta${i}-${tag}@example.edu`, error: 'courses.errStaffLimit' })),
    );
    const done = await applied(w, run);
    expect(done.counts).toMatchObject({ applied_added: 1 });
    expect(await staffCount(done.courses?.[0]?.course_id ?? '')).toBe(MAX);
  });

  it('merging two staff accounts of a full course is never refused and frees a seat', async () => {
    const c = await courseWith(MAX - 2);
    const a = await createUser({ role: 'teacher' });
    const b = await createUser({ role: 'teacher' });
    await addMember(c.cid, a, 'ta');
    await addMember(c.cid, b, 'ta');
    const elsewhere = await courseWith(MAX - 1);
    await addMember(elsewhere.cid, b, 'ta');
    await mergeData(env, a.id, b.id, {});
    expect(await staffCount(c.cid)).toBe(MAX - 1);
    expect(await staffCount(elsewhere.cid)).toBe(MAX);
  });

  it('a copied course starts with its new owner alone', async () => {
    const c = await courseWith(MAX);
    const res = await call('POST', `/courses/${c.cid}/copy`, {
      headers: { ...c.headers, 'Idempotency-Key': crypto.randomUUID() },
      body: { title: 'Copy' },
    });
    expect(res.status).toBeLessThan(300);
    const { course } = await res.json<{ course: { id: string } }>();
    expect(await staffCount(course.id)).toBe(1);
  });
});
