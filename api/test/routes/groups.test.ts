import { d1 } from '../pg';
/** T-ROS-08 manual groups, T-ROS-09 automatic groups, S-ROS-01 a student sees their own group. */
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';

interface Member {
  user_id: string;
  display_name: string;
  student_no: string | null;
  seat_no: number | null;
}
interface Group {
  id: string;
  name: string;
  sort: number;
  members: Member[];
}
interface GroupList {
  groups: Group[];
  ungrouped: Member[] | null;
}

async function setup(n = 6) {
  const t = await createUser({ role: 'teacher' });
  const cid = await createCourse(t);
  const students: TestUser[] = [];
  for (let i = 0; i < n; i++) {
    const s = await createUser();
    await addMember(cid, s, 'student', i + 1);
    students.push(s);
  }
  return { t, cid, h: await bearer(t), students };
}
const ids = (ms: { user_id: string }[]) => ms.map((m) => m.user_id);
const sid = (students: TestUser[], i: number) => students[i]?.id ?? '';

describe('manual groups (T-ROS-08)', () => {
  it('creates groups with default names, moves members between groups, renames and deletes', async () => {
    const { cid, h, students } = await setup(4);
    const a = await call('POST', `/courses/${cid}/groups`, { body: { user_ids: [sid(students, 0), sid(students, 1)] }, headers: h });
    expect(a.status).toBe(201);
    const ga = await a.json<Group>();
    expect(ga).toMatchObject({ name: POLICY.GROUP_DEFAULT_NAME, sort: 1 });
    expect(ids(ga.members)).toEqual([sid(students, 0), sid(students, 1)]);

    // No body at all is fine: next default name.
    const gb = await (await call('POST', `/courses/${cid}/groups`, { headers: h })).json<Group>();
    expect(gb).toMatchObject({ name: '第 02 組', sort: 2, members: [] });

    // PUT overwrites group B; student 1 leaves group A (one group per student).
    const put = await call('PUT', `/groups/${gb.id}/members`, { body: { user_ids: [sid(students, 1), sid(students, 2)] }, headers: h });
    expect(ids((await put.json<Group>()).members)).toEqual([sid(students, 1), sid(students, 2)]);

    const list = await (await call('GET', `/courses/${cid}/groups`, { headers: h })).json<GroupList>();
    expect(list.groups.map((g) => [g.name, ids(g.members)])).toEqual([
      ['第 01 組', [sid(students, 0)]],
      ['第 02 組', [sid(students, 1), sid(students, 2)]],
    ]);
    expect(ids(list.ungrouped ?? [])).toEqual([sid(students, 3)]);

    // Rename; duplicate names are refused.
    const ren = await call('PATCH', `/groups/${ga.id}`, { body: { name: '紅隊' }, headers: h });
    expect(await ren.json()).toMatchObject({ name: '紅隊' });
    expect(await errCode(await call('PATCH', `/groups/${gb.id}`, { body: { name: '紅隊' }, headers: h }))).toBe('group.errNameTaken');
    expect(await errCode(await call('POST', `/courses/${cid}/groups`, { body: { name: '紅隊' }, headers: h }))).toBe('group.errNameTaken');

    // Disband one group: its members become ungrouped; the name is free again.
    expect((await call('DELETE', `/groups/${ga.id}`, { headers: h })).status).toBe(204);
    expect((await call('PATCH', `/groups/${ga.id}`, { body: { name: 'x' }, headers: h })).status).toBe(404);
    const after = await (await call('GET', `/courses/${cid}/groups`, { headers: h })).json<GroupList>();
    expect(after.groups).toHaveLength(1);
    expect(ids(after.ungrouped ?? []).sort()).toEqual([sid(students, 0), sid(students, 3)].sort());
    expect((await call('POST', `/courses/${cid}/groups`, { body: { name: '紅隊' }, headers: h })).status).toBe(201);
  });

  it('only accepts active students of the course as members', async () => {
    const { cid, h, t } = await setup(1);
    const outsider = await createUser();
    const res = await call('POST', `/courses/${cid}/groups`, { body: { user_ids: [outsider.id] }, headers: h });
    expect(await res.json()).toMatchObject({
      error: { code: 'common.errValidation', fields: { user_ids: 'group.validation.notStudent' } },
    });
    const staff = await call('POST', `/courses/${cid}/groups`, { body: { user_ids: [t.id] }, headers: h });
    expect(await errCode(staff)).toBe('common.errValidation');
  });

  it('removing a student from the course drops them from their group', async () => {
    const { cid, h, students } = await setup(2);
    const g = await (
      await call('POST', `/courses/${cid}/groups`, { body: { user_ids: ids(students.map((s) => ({ user_id: s.id }))) }, headers: h })
    ).json<Group>();
    expect((await call('DELETE', `/courses/${cid}/members/${sid(students, 0)}`, { headers: h })).status).toBe(204);
    const row = await d1.prepare(`SELECT COUNT(*) AS n FROM group_members WHERE group_id = ?`).bind(g.id).first<{ n: number }>();
    expect(row?.n).toBe(1);
  });

  it('refuses more than GROUPS_MAX groups', async () => {
    const { cid, h } = await setup(0);
    const t = Date.now();
    await d1.batch(
      Array.from({ length: POLICY.GROUPS_MAX }, (_, i) =>
        d1
          .prepare(`INSERT INTO groups (id, course_id, name, sort, created_at) VALUES (?, ?, ?, ?, ?)`)
          .bind(crypto.randomUUID(), cid, `g${i}`, i, t),
      ),
    );
    expect(await errCode(await call('POST', `/courses/${cid}/groups`, { headers: h }))).toBe('group.errTooMany');
  });
});

describe('automatic groups (T-ROS-09)', () => {
  it('replaces all groups with N balanced random groups covering the whole class', async () => {
    const { cid, h, students } = await setup(7);
    await call('POST', `/courses/${cid}/groups`, { body: { name: 'old', user_ids: [sid(students, 0)] }, headers: h });
    const res = await call('POST', `/courses/${cid}/groups/auto`, { body: { group_count: 3 }, headers: h });
    expect(res.status).toBe(200);
    const list = await res.json<GroupList>();
    expect(list.groups.map((g) => g.name)).toEqual(['第 01 組', '第 02 組', '第 03 組']);
    expect(list.groups.map((g) => g.members.length).sort()).toEqual([2, 2, 3]);
    expect(list.groups.flatMap((g) => ids(g.members)).sort()).toEqual(students.map((s) => s.id).sort());
    expect(list.ungrouped).toEqual([]);
  });

  it('names default groups in the creator locale', async () => {
    const { cid, h, t } = await setup(4);
    await d1.prepare(`UPDATE users SET locale = 'en' WHERE id = ?`).bind(t.id).run();
    const manual = await (await call('POST', `/courses/${cid}/groups`, { headers: h })).json<Group>();
    expect(manual.name).toBe('Group 01');
    const res = await call('POST', `/courses/${cid}/groups/auto`, { body: { group_count: 2 }, headers: h });
    const list = await res.json<GroupList>();
    expect(list.groups.map((g) => g.name)).toEqual(['Group 01', 'Group 02']);
  });

  it('two taps at once both succeed and leave one set of groups, everyone in one of them', async () => {
    const { cid, h, students } = await setup(6);
    const auto = () => call('POST', `/courses/${cid}/groups/auto`, { body: { group_count: 3 }, headers: h });
    await auto();
    expect((await Promise.all([auto(), auto(), auto()])).map((r) => r.status)).toEqual([200, 200, 200]);
    const list = await (await call('GET', `/courses/${cid}/groups`, { headers: h })).json<GroupList>();
    expect(list.groups).toHaveLength(3);
    expect(list.groups.flatMap((g) => ids(g.members)).sort()).toEqual(students.map((s) => s.id).sort());
  });

  it('rejects more groups than students', async () => {
    const { cid, h } = await setup(2);
    const res = await call('POST', `/courses/${cid}/groups/auto`, { body: { group_count: 3 }, headers: h });
    expect(await res.json()).toMatchObject({ error: { fields: { group_count: 'group.validation.countTooLarge' } } });
  });

  it('DELETE /courses/{cid}/groups disbands every group', async () => {
    const { cid, h } = await setup(4);
    await call('POST', `/courses/${cid}/groups/auto`, { body: { group_count: 2 }, headers: h });
    expect((await call('DELETE', `/courses/${cid}/groups`, { headers: h })).status).toBe(204);
    const list = await (await call('GET', `/courses/${cid}/groups`, { headers: h })).json<GroupList>();
    expect(list.groups).toEqual([]);
    expect(list.ungrouped).toHaveLength(4);
  });
});

describe('student view (S-ROS-01)', () => {
  it('a student sees only their own group, without classmates’ student numbers', async () => {
    const { cid, h, students } = await setup(4);
    await d1.prepare(`UPDATE course_members SET student_no = 'B' || seat_no WHERE course_id = ?`).bind(cid).run();
    await call('POST', `/courses/${cid}/groups`, { body: { user_ids: [sid(students, 0), sid(students, 1)] }, headers: h });
    await call('POST', `/courses/${cid}/groups`, { body: { user_ids: [sid(students, 2)] }, headers: h });

    const me = await call('GET', `/courses/${cid}/groups`, { headers: await bearer(students[1] ?? { id: '' }) });
    expect(me.status).toBe(200);
    const body = await me.json<GroupList>();
    expect(body.ungrouped).toBeNull();
    expect(body.groups).toHaveLength(1);
    expect(body.groups[0]?.members.map((m) => [m.user_id, m.student_no])).toEqual([
      [sid(students, 0), null],
      [sid(students, 1), null],
    ]);

    const alone = await (
      await call('GET', `/courses/${cid}/groups`, { headers: await bearer(students[3] ?? { id: '' }) })
    ).json<GroupList>();
    expect(alone.groups).toEqual([]);
    // Students cannot write.
    expect((await call('POST', `/courses/${cid}/groups`, { headers: await bearer(students[3] ?? { id: '' }) })).status).toBe(403);
  });
});
