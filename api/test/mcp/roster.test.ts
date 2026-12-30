/** teacher:roster through the gateway (docs/11-mcp-server.md §4.3.4, §8): who may, what is written down, and putting it back. */
import { describe, expect, it } from 'vitest';
import type { McpScope } from '../../src/mcp/contract';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';
import { d1 } from '../pg';
import { changesOf, field, inviting, ok, undo, via, type Answer } from './helpers';

const ROSTER: McpScope[] = ['teacher:roster'];

async function course(n = 3) {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher);
  // Reads in another language than the teacher: what is compared must not depend on it.
  const ta = await createUser({ role: 'ta', locale: 'en' });
  await addMember(cid, ta, 'ta');
  const students: TestUser[] = [];
  for (let i = 0; i < n; i++) {
    const s = await createUser();
    await addMember(cid, s, 'student', i + 1);
    students.push(s);
  }
  return { teacher, ta, cid, students, at: `/courses/${cid}` };
}
const get = async (u: TestUser, path: string) => {
  const res = await call('GET', path, { headers: await bearer(u) });
  return { status: res.status, body: await res.json<Answer>() };
};
const newest = async (u: TestUser, cid: string) => (await changesOf(u, cid))[0];
const undone = async (u: TestUser, cid: string) => {
  const res = await undo(u, (await newest(u, cid))?.id);
  expect(res.status, await res.text()).toBe(204);
};

describe('students', () => {
  it('one is added, and taken out again; one who is there already leaves no mark', async () => {
    const { teacher, ta, cid, at, students } = await course();
    const made = await ok(
      via(ta, ROSTER, 'POST', `${at}/members`, { email: 'new@school.edu', display_name: 'New', student_no: 'B9' }, inviting),
    );
    expect(await newest(teacher, cid)).toMatchObject({
      target: 'member',
      action: 'create',
      target_id: made.user_id,
      title: 'New',
      by: { id: ta.id },
      can_undo: true,
    });
    expect(field(await newest(teacher, cid), 'student_no')?.after).toBe('B9');
    expect(JSON.stringify(await newest(teacher, cid))).not.toContain('new@school.edu');
    await ok(via(ta, ROSTER, 'POST', `${at}/members`, { email: 'new@school.edu' }, inviting));
    expect(await changesOf(teacher, cid)).toHaveLength(1);
    await undone(teacher, cid);
    expect((await get(teacher, `${at}/members/${made.user_id}`)).status).toBe(404);
    expect((await get(teacher, `${at}/members/${students[0]?.id}`)).status).toBe(200);
  });

  it('one who was removed comes back as they were, with the seat and the group', async () => {
    const { teacher, ta, cid, at, students } = await course();
    const [s] = students as [TestUser];
    const h = await bearer(teacher);
    await call('PATCH', `${at}/members/${s.id}/student-no`, { headers: h, body: { student_no: 'A1' } });
    const g = await (await call('POST', `${at}/groups`, { headers: h, body: { name: 'Red', user_ids: [s.id] } })).json<{ id: string }>();
    const before = (await get(teacher, `${at}/members/${s.id}`)).body;
    expect(before).toMatchObject({ student_no: 'A1', seat_no: 1, group: { id: g.id, name: 'Red' } });
    await ok(via(ta, ROSTER, 'DELETE', `${at}/members/${s.id}`));
    expect((await get(teacher, `${at}/members/${s.id}`)).status).toBe(404);
    expect(await newest(teacher, cid)).toMatchObject({ target: 'member', action: 'delete', target_id: s.id, can_undo: true });
    await undone(teacher, cid);
    expect((await get(teacher, `${at}/members/${s.id}`)).body).toEqual(before);
    const audit = d1.prepare(`SELECT COUNT(*)::int AS n FROM audit_events WHERE course_id = ? AND action = 'roster.restore'`).bind(cid);
    expect(await audit.first<{ n: number }>()).toEqual({ n: 1 });
  });

  it('is not restored past 30 days, into a frozen roster, over a taken number, or by an outsider', async () => {
    const { teacher, cid, at, students } = await course();
    const [s, other] = students as [TestUser, TestUser];
    const h = await bearer(teacher);
    const restore = async (headers = h) => call('POST', `${at}/members/${s.id}/restore`, { headers, body: {} });
    await call('PATCH', `${at}/members/${s.id}/student-no`, { headers: h, body: { student_no: 'A1' } });
    await call('DELETE', `${at}/members/${s.id}`, { headers: h });

    expect((await restore(await bearer(await createUser({ role: 'teacher' })))).status).toBe(404);
    expect((await restore(await bearer(other))).status).toBe(403);
    expect((await call('POST', `${at}/members/${crypto.randomUUID()}/restore`, { headers: h, body: {} })).status).toBe(404);

    await call('POST', `${at}/roster-freeze`, { headers: h });
    expect(await errCode(await restore())).toBe('roster.errFrozen');
    await call('DELETE', `${at}/roster-freeze`, { headers: h });

    await call('PATCH', `${at}/members/${other.id}/student-no`, { headers: h, body: { student_no: 'A1' } });
    expect((await restore()).status).toBe(400);
    await call('PATCH', `${at}/members/${other.id}/student-no`, { headers: h, body: { student_no: null } });

    const removedAt = (ms: number) =>
      d1.prepare('UPDATE course_members SET removed_at = ? WHERE course_id = ? AND user_id = ?').bind(ms, cid, s.id).run();
    await removedAt(Date.now() - POLICY.AI_CHANGE_RETENTION - 60_000);
    expect((await restore()).status).toBe(404);
    await removedAt(Date.now() - 1000);
    // The seat went to someone else: the student sits at the end.
    await d1.prepare('UPDATE course_members SET seat_no = 1 WHERE course_id = ? AND user_id = ?').bind(cid, other.id).run();
    expect((await restore()).status).toBe(200);
    expect((await get(teacher, `${at}/members/${s.id}`)).body).toMatchObject({ seat_no: 4, student_no: 'A1' });
    expect((await restore()).status).toBe(200);
  });

  it('through the tool too, and taken back', async () => {
    const { teacher, ta, cid, at, students } = await course();
    const [s] = students as [TestUser];
    await call('DELETE', `${at}/members/${s.id}`, { headers: await bearer(teacher) });
    await ok(via(ta, ROSTER, 'POST', `${at}/members/${s.id}/restore`, {}));
    expect(await newest(teacher, cid)).toMatchObject({ target: 'member', action: 'create', target_id: s.id, can_undo: true });
    await ok(via(ta, ROSTER, 'POST', `${at}/members/${s.id}/restore`, {}));
    expect(await changesOf(teacher, cid)).toHaveLength(1);
    await undone(teacher, cid);
    expect((await get(teacher, `${at}/members/${s.id}`)).status).toBe(404);
  });

  it('auditing, student number and order are put back', async () => {
    const { teacher, ta, cid, at, students } = await course();
    const [a, b, c] = students as [TestUser, TestUser, TestUser];
    const one = `${at}/members/${a.id}`;
    await ok(via(ta, ROSTER, 'PATCH', one, { auditing: true }));
    expect(field(await newest(teacher, cid), 'auditing')).toEqual({ field: 'auditing', before: false, after: true });
    await undone(teacher, cid);
    await ok(via(ta, ROSTER, 'PATCH', `${one}/student-no`, { student_no: 'B2' }));
    expect(field(await newest(teacher, cid), 'student_no')).toEqual({ field: 'student_no', before: null, after: 'B2' });
    await undone(teacher, cid);
    expect((await get(teacher, one)).body).toMatchObject({ auditing: false, student_no: null });

    await d1
      .prepare(`UPDATE course_members SET student_no = 'C3', student_no_state = 'claimed' WHERE course_id = ? AND user_id = ?`)
      .bind(cid, a.id)
      .run();
    await ok(via(ta, ROSTER, 'PATCH', `${one}/student-no`, {}));
    expect(await newest(teacher, cid)).toMatchObject({ can_undo: false });

    // Dismissing a number that was taken when they joined is written down, and final.
    await d1
      .prepare(
        `UPDATE course_members SET student_no = NULL, student_no_state = NULL, student_no_taken = 'C3' WHERE course_id = ? AND user_id = ?`,
      )
      .bind(cid, a.id)
      .run();
    await ok(via(ta, ROSTER, 'PATCH', `${one}/student-no`, { student_no: null }));
    const dismissed = await newest(teacher, cid);
    expect(field(dismissed, 'student_no_taken')).toEqual({ field: 'student_no_taken', before: 'C3', after: null });
    expect(dismissed).toMatchObject({ can_undo: false });

    await ok(via(ta, ROSTER, 'POST', `${at}/members/reorder`, { user_ids: [c.id, b.id, a.id] }));
    const order = async () => (await get(teacher, `${at}/members/order`)).body.order.map((m) => m.user_id);
    expect(await order()).toEqual([c.id, b.id, a.id]);
    expect(await newest(teacher, cid)).toMatchObject({ target: 'roster', can_undo: true });
    await undone(ta, cid);
    expect(await order()).toEqual([a.id, b.id, c.id]);
  });
});

describe('staff', () => {
  it('only teachers of the course add and remove them, and put them back', async () => {
    const { teacher, ta, cid, at } = await course(0);
    for (const [method, path, body] of [
      ['POST', `${at}/tas`, { email: 'x@school.edu' }],
      ['DELETE', `${at}/tas/${ta.id}`, undefined],
      ['POST', `${at}/teachers`, { email: 'x@school.edu' }],
      ['DELETE', `${at}/teachers/${teacher.id}`, undefined],
      ['POST', `${at}/roster-freeze`, undefined],
      ['DELETE', `${at}/roster-freeze`, undefined],
    ] as const) {
      expect((await via(ta, ROSTER, method, path, body)).status, `${method} ${path}`).toBe(403);
    }
    expect(await changesOf(teacher, cid)).toEqual([]);

    await ok(via(teacher, ROSTER, 'DELETE', `${at}/tas/${ta.id}`));
    expect(await newest(teacher, cid)).toMatchObject({ target: 'staff', action: 'delete', target_id: ta.id, can_undo: true });
    // An assistant who is left cannot bring the other one back.
    const second = await createUser({ role: 'ta' });
    await addMember(cid, second, 'ta');
    expect((await call('POST', `${at}/members/${ta.id}/restore`, { headers: await bearer(second), body: {} })).status).toBe(403);
    await undone(teacher, cid);
    expect((await get(teacher, `${at}/members/${ta.id}`)).body).toMatchObject({ course_role: 'ta' });

    const made = await ok(via(teacher, ROSTER, 'POST', `${at}/tas`, { email: 'helper@school.edu', display_name: 'Helper' }, inviting));
    expect(await newest(teacher, cid)).toMatchObject({ target: 'staff', action: 'create', target_id: made.ta.user_id, title: 'Helper' });
    await undone(teacher, cid);
    expect((await get(teacher, `${at}/members/${made.ta.user_id}`)).status).toBe(404);
  });

  it('a co-teacher is added, removed and put back; a former assistant stays a teacher', async () => {
    const { teacher, cid, at } = await course(0);
    const emailOf = async (u: TestUser) =>
      (await d1.prepare('SELECT email FROM users WHERE id = ?').bind(u.id).first<{ email: string }>())?.email ?? '';
    const [colleague, promoted] = [await createUser({ role: 'teacher' }), await createUser({ role: 'teacher' })];
    await ok(via(teacher, ROSTER, 'POST', `${at}/teachers`, { email: await emailOf(colleague) }));
    expect(await newest(teacher, cid)).toMatchObject({ target: 'staff', action: 'create', target_id: colleague.id, can_undo: true });
    await undone(teacher, cid);
    await call('POST', `${at}/teachers`, { headers: await bearer(teacher), body: { email: await emailOf(colleague) } });
    await ok(via(teacher, ROSTER, 'DELETE', `${at}/teachers/${colleague.id}`));
    await undone(teacher, cid);
    expect((await get(teacher, `${at}/members/${colleague.id}`)).body).toMatchObject({ course_role: 'owner' });

    await addMember(cid, promoted, 'ta');
    await ok(via(teacher, ROSTER, 'POST', `${at}/teachers`, { email: await emailOf(promoted) }));
    expect(await newest(teacher, cid)).toMatchObject({ target_id: promoted.id, can_undo: false });
  });
});

describe('the course', () => {
  it('join code, freeze and invitations', async () => {
    const { teacher, cid, at } = await course(1);
    await call('DELETE', `${at}/join-code`, { headers: await bearer(teacher) });
    await ok(via(teacher, ROSTER, 'POST', `${at}/join-code`));
    expect(field(await newest(teacher, cid), 'join_code_enabled')).toEqual({ field: 'join_code_enabled', before: false, after: true });
    await undone(teacher, cid);
    expect((await get(teacher, at)).body).toMatchObject({ join_code_enabled: false });
    await ok(via(teacher, ROSTER, 'POST', `${at}/join-code`));
    await ok(via(teacher, ROSTER, 'POST', `${at}/join-code`));
    expect(await newest(teacher, cid)).toMatchObject({ can_undo: false });
    await ok(via(teacher, ROSTER, 'DELETE', `${at}/join-code`));
    expect(await newest(teacher, cid)).toMatchObject({ target: 'course', action: 'edit', can_undo: false });

    const frozen = async () => (await get(teacher, `${at}/roster-freeze`)).body.frozen !== null;
    await ok(via(teacher, ROSTER, 'POST', `${at}/roster-freeze`));
    await undone(teacher, cid);
    expect(await frozen()).toBe(false);
    await ok(via(teacher, ROSTER, 'POST', `${at}/roster-freeze`));
    await ok(via(teacher, ROSTER, 'DELETE', `${at}/roster-freeze`));
    await undone(teacher, cid);
    expect(await frozen()).toBe(true);

    await ok(via(teacher, ROSTER, 'POST', `${at}/invites/renew`));
  });
});

describe('groups', () => {
  it('every change is written down as the whole arrangement, and put back', async () => {
    const { teacher, ta, cid, at, students } = await course(4);
    const [a, b, c] = students as [TestUser, TestUser, TestUser];
    const layout = async (u = teacher) => (await get(u, `${at}/groups/layout`)).body.groups;
    const red = await ok(via(ta, ROSTER, 'POST', `${at}/groups`, { name: 'Red', user_ids: [a.id, b.id] }));
    expect(await newest(teacher, cid)).toMatchObject({ target: 'group', title: 'Red', can_undo: true });
    // Without a name: a default one, which each reader sees in their own language.
    await ok(via(teacher, ROSTER, 'POST', `${at}/groups`, { user_ids: [c.id] }));
    const start = await layout();
    expect(await layout(ta)).toEqual(start);

    const calls = [
      ['PATCH', `/groups/${red.id}`, { name: 'Blue' }],
      ['PUT', `/groups/${red.id}/members`, { user_ids: [c.id] }],
      ['DELETE', `/groups/${red.id}`, undefined],
      ['POST', `${at}/groups/auto`, { group_count: 2 }],
      ['DELETE', `${at}/groups`, undefined],
      ['POST', `${at}/groups`, { user_ids: [a.id, c.id] }],
    ] as const;
    for (const [method, path, body] of calls) {
      const n = (await changesOf(teacher, cid)).length;
      await ok(via(teacher, ROSTER, method, path, body));
      expect(await layout(), path).not.toEqual(start);
      expect(await changesOf(teacher, cid), `${method} ${path}`).toHaveLength(n + 1);
      await undone(ta, cid);
      expect(await layout(), `${method} ${path}`).toEqual(start);
    }
  });

  it('a layout names groups of this course only, each student once', async () => {
    const [one, other] = [await course(1), await course(1)];
    const h = await bearer(one.teacher);
    const foreign = await ok(via(other.teacher, ROSTER, 'POST', `${other.at}/groups`, { name: 'X' }));
    const own = await ok(via(one.teacher, ROSTER, 'POST', `${one.at}/groups`, { name: 'Y' }));
    const put = async (groups: unknown[]) => (await call('PUT', `${one.at}/groups/layout`, { headers: h, body: { groups } })).status;
    expect(await put([{ id: foreign.id, user_ids: [] }])).toBe(404);
    expect(await put([{ id: own.id, user_ids: [other.students[0]?.id] }])).toBe(200);
    expect((await get(one.teacher, `${one.at}/groups/layout`)).body.groups).toMatchObject([{ id: own.id, members: [] }]);
    expect(
      await put([
        { id: own.id, user_ids: [] },
        { id: own.id, user_ids: [] },
      ]),
    ).toBe(400);
    expect(await put([])).toBe(200);
    await d1.prepare('UPDATE groups SET deleted_at = 1 WHERE id = ?').bind(own.id).run();
    expect(await put([{ id: own.id, user_ids: [] }])).toBe(404);
  });
});

it('a student, an outsider and a connection without the scope change nothing', async () => {
  const { teacher, cid, at, students } = await course();
  const [s, other] = students as [TestUser, TestUser];
  const outsider = await createUser({ role: 'teacher' });
  for (const [method, path, body] of [
    ['DELETE', `${at}/members/${other.id}`, undefined],
    ['PATCH', `${at}/members/${other.id}`, { auditing: true }],
    ['POST', `${at}/join-code`, undefined],
    ['POST', `${at}/groups`, { name: 'Z' }],
  ] as const) {
    expect((await via(outsider, ROSTER, method, path, body)).status).toBe(404);
    await expect(via(teacher, ['teacher:read'], method, path, body)).rejects.toThrow('forbidden');
    // The scope counts only in courses the person teaches.
    const asStudent = await via(s, ROSTER, method, path, body).then(
      (r) => r.status,
      (e: unknown) => (e as Error).message,
    );
    expect([403, 'forbidden', 'role_not_allowed']).toContain(asStudent);
  }
  expect(await changesOf(teacher, cid)).toEqual([]);
});
