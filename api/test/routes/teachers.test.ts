/** Co-teachers and permission levels (SDD §22.14). */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createUser } from '../helpers/fixtures';

async function setup() {
  const primary = await createUser({ role: 'teacher' });
  const res = await call('POST', '/courses', { body: { title: 'Physics' }, headers: await bearer(primary) });
  const { id: cid } = await res.json<{ id: string }>();
  return { primary, cid, hp: await bearer(primary) };
}

describe('/courses/{cid}/teachers', () => {
  it('adds an existing teacher, who then has full staff rights except deleting the course', async () => {
    const { cid, hp } = await setup();
    const co = await createUser({ role: 'teacher' });
    const hc = await bearer(co);
    const add = await call('POST', `/courses/${cid}/teachers`, { headers: hp, body: { email: co.email } });
    expect(add.status).toBe(201);
    expect(await add.json()).toMatchObject({ teacher: { user_id: co.id, level: 'teacher' }, already_member: false });
    expect((await call('POST', `/courses/${cid}/teachers`, { headers: hp, body: { email: co.email } })).status).toBe(200);

    const detail = await (
      await call('GET', `/courses/${cid}`, { headers: hc })
    ).json<{ role: string; is_primary: boolean; join_code: string }>();
    expect(detail).toMatchObject({ role: 'owner', is_primary: false });
    expect(detail.join_code).toBeTruthy();
    // Teacher-level rights: TAs and archiving.
    const ta = await createUser({ role: 'ta' });
    expect((await call('POST', `/courses/${cid}/tas`, { headers: hc, body: { email: ta.email } })).status).toBe(201);
    expect((await call('POST', `/courses/${cid}/archive`, { headers: hc })).status).toBe(200);
    expect((await call('POST', `/courses/${cid}/unarchive`, { headers: hc })).status).toBe(200);
    // Not deleting, not removing the primary.
    expect(await errCode(await call('DELETE', `/courses/${cid}`, { headers: hc }))).toBe('courses.errPrimaryOnly');

    const staff = await (await call('GET', `/courses/${cid}/staff`, { headers: hc })).json<{ results: { level: string }[] }>();
    expect(staff.results.map((r) => r.level)).toEqual(['primary', 'teacher', 'ta']);
  });

  it('promotes a TA in place; refuses students, non-teachers and unknown e-mails', async () => {
    const { cid, hp } = await setup();
    const t = await createUser({ role: 'teacher' });
    await call('POST', `/courses/${cid}/tas`, { headers: hp, body: { email: t.email } });
    const promoted = await call('POST', `/courses/${cid}/teachers`, { headers: hp, body: { email: t.email } });
    expect((await promoted.json<{ teacher: { level: string } }>()).teacher.level).toBe('teacher');
    const student = await createUser();
    expect(await errCode(await call('POST', `/courses/${cid}/teachers`, { headers: hp, body: { email: student.email } }))).toBe(
      'teachers.errNotTeacher',
    );
    expect(await errCode(await call('POST', `/courses/${cid}/teachers`, { headers: hp, body: { email: 'nobody@school.edu' } }))).toBe(
      'teachers.errNoAccount',
    );
    const enrolled = await createUser({ role: 'teacher' });
    await addMember(cid, enrolled, 'student');
    expect(await errCode(await call('POST', `/courses/${cid}/teachers`, { headers: hp, body: { email: enrolled.email } }))).toBe(
      'tas.errNotEligible',
    );
    // A TA cannot add teachers.
    const ta = await createUser({ role: 'ta' });
    await call('POST', `/courses/${cid}/tas`, { headers: hp, body: { email: ta.email } });
    expect((await call('POST', `/courses/${cid}/teachers`, { headers: await bearer(ta), body: { email: t.email } })).status).toBe(403);
  });

  it('only the primary removes a co-teacher; a co-teacher may leave; the primary stays', async () => {
    const { primary, cid, hp } = await setup();
    const a = await createUser({ role: 'teacher' });
    const b = await createUser({ role: 'teacher' });
    for (const u of [a, b]) await call('POST', `/courses/${cid}/teachers`, { headers: hp, body: { email: u.email } });
    const ha = await bearer(a);
    expect(await errCode(await call('DELETE', `/courses/${cid}/teachers/${b.id}`, { headers: ha }))).toBe('courses.errPrimaryOnly');
    expect(await errCode(await call('DELETE', `/courses/${cid}/teachers/${primary.id}`, { headers: ha }))).toBe('courses.errPrimaryOnly');
    expect(await errCode(await call('DELETE', `/courses/${cid}/teachers/${primary.id}`, { headers: hp }))).toBe('teachers.errPrimary');
    expect((await call('DELETE', `/courses/${cid}/teachers/${a.id}`, { headers: ha })).status).toBe(204); // leaves
    expect((await call('GET', `/courses/${cid}`, { headers: ha })).status).toBe(404);
    expect((await call('DELETE', `/courses/${cid}/teachers/${b.id}`, { headers: hp })).status).toBe(204);
  });
});
