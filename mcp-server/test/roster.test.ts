import { describe, expect, it } from 'vitest';
import { TOOLS } from '../src/tools';
import { classroomApi, ID, runTool, twice } from './fake';

const C = ID(9);
const at = `/courses/${C}`;
const [A, B, D] = [ID(1), ID(2), ID(3)];
const people = [A, B, D].map((user_id, i) => ({ user_id, display_name: `S${i}`, seat_no: i + 1, email: 'secret@school.edu' }));
const class_ = { [`GET ${at}`]: { title: 'Course' }, [`GET ${at}/members`]: { results: people } };

it('every tool that writes asks first', () => {
  const writing = TOOLS.filter((t) => t.scopes.includes('teacher:roster') && t.effect !== 'read');
  expect(writing.length).toBeGreaterThan(15);
  for (const t of writing) expect(Object.keys(t.input.shape), t.name).toContain('confirm');
});

describe('members', () => {
  it('are listed without addresses', async () => {
    const staff = { results: [{ user_id: A, display_name: 'T', level: 'primary', email: 'secret@school.edu' }] };
    const diffs = { results: [{ id: ID(4), added: people, removed: [], missing: [{ user_id: null, email: 'secret@school.edu' }] }] };
    const { api } = classroomApi({ ...class_, [`GET ${at}/staff`]: staff, [`GET ${at}/roster-diffs`]: diffs });
    for (const name of ['list_roster', 'list_staff', 'list_roster_changes']) {
      const text = JSON.stringify(await runTool(name, { course_id: C }, api));
      expect(text, name).toContain(A);
      expect(text, name).not.toContain('secret@');
    }
  });

  it('are added one by one, after the list was shown', async () => {
    const { api, writes } = classroomApi({ [`GET ${at}`]: { title: 'Course' }, POST: { user_id: A, already_member: false } });
    const students = [{ email: 'a@school.edu', student_no: 'B1' }, { email: 'b@school.edu' }];
    const { will } = await twice('add_students', { course_id: C, students }, api, () => {
      expect(writes()).toEqual([]);
    });
    expect(will).toMatchObject({ course: 'Course', add: students, count: 2 });
    expect(writes()).toEqual(students.map((s) => ['POST', `${at}/members`, s]));
  });

  it('are removed by name, and only those of this course', async () => {
    const { api, writes } = classroomApi({ ...class_, DELETE: {} });
    const { will } = await twice('remove_students', { course_id: C, user_ids: [B, A] }, api, () => {
      expect(writes()).toEqual([]);
    });
    expect(will).toMatchObject({ count: 2, remove: [{ display_name: 'S1' }, { display_name: 'S0' }] });
    expect(writes().map(([, path]) => path)).toEqual([`${at}/members/${B}`, `${at}/members/${A}`]);
    await expect(runTool('remove_students', { course_id: C, user_ids: [ID(8)] }, api)).rejects.toThrow(ID(8));
  });

  it('get a new order, everyone else in theirs', async () => {
    const { api, writes } = classroomApi({ ...class_, POST: {} });
    const { will } = await twice('reorder_students', { course_id: C, user_ids: [D] }, api);
    expect(will.count).toBe(3);
    await twice('reorder_students', { course_id: C, user_ids: [A], after_user_id: B }, api);
    expect(writes().map(([, , body]) => body)).toEqual([{ user_ids: [D, A, B] }, { user_ids: [B, A, D] }]);
    await expect(runTool('reorder_students', { course_id: C, user_ids: [A], after_user_id: A }, api)).rejects.toThrow('twice');
  });

  it('one change sends only what was given', async () => {
    const { api, writes } = classroomApi({ ...class_, PATCH: {} });
    await twice('update_student', { course_id: C, user_id: A, student_no: null }, api);
    expect(writes()).toEqual([['PATCH', `${at}/members/${A}/student-no`, { student_no: null }]]);
    await expect(runTool('update_student', { course_id: C, user_id: A }, api)).rejects.toThrow('Give auditing');
  });

  it('says from whom a number is taken', async () => {
    const claimed = people.map((p) => (p.user_id === B ? { ...p, student_no: 'B1', student_no_state: 'claimed' } : p));
    const { api } = classroomApi({ [`GET ${at}`]: {}, [`GET ${at}/members`]: { results: claimed }, PATCH: {} });
    const { will } = await twice('update_student', { course_id: C, user_id: A, student_no: 'B1' }, api);
    expect(will.takes_number_from).toMatchObject([{ user_id: B, student_no: 'B1' }]);
    const otherCase = await twice('update_student', { course_id: C, user_id: A, student_no: 'b1' }, api);
    expect(otherCase.will.takes_number_from).toMatchObject([{ user_id: B, student_no: 'B1' }]);
    expect((await twice('update_student', { course_id: C, user_id: A, student_no: 'B2' }, api)).will).not.toHaveProperty(
      'takes_number_from',
    );
  });

  it('a number that was taken when a student joined is shown, and settling it is final', async () => {
    const waiting = people.map((p) => (p.user_id === A ? { ...p, student_no: null, student_no_state: null, student_no_taken: 'B1' } : p));
    const { api, writes } = classroomApi({ [`GET ${at}`]: {}, [`GET ${at}/members`]: { results: waiting }, PATCH: {} });
    expect(await runTool('list_roster', { course_id: C, student_no_state: 'conflict' }, api)).toMatchObject({
      results: [{ user_id: A, student_no_taken: 'B1' }, {}, {}],
    });
    for (const student_no of ['B7', null]) {
      const { will } = await twice('update_student', { course_id: C, user_id: A, student_no }, api);
      expect(will).toMatchObject({ now: { student_no_taken: 'B1' }, note: expect.stringContaining('cannot be taken back') as string });
    }
    expect(writes().map(([, , body]) => body)).toEqual([{ student_no: 'B7' }, { student_no: null }]);
    const other = await twice('update_student', { course_id: C, user_id: B, student_no: 'B8' }, api);
    expect(other.will.note).not.toContain('cannot be taken back');
  });

  it('a large class is told that an order may be final', async () => {
    const many = Array.from({ length: 300 }, (_, i) => ({ user_id: ID(100 + i), seat_no: i + 1 }));
    const { api } = classroomApi({ [`GET ${at}`]: {}, [`GET ${at}/members`]: { results: many }, POST: {} });
    const { will } = await twice('reorder_students', { course_id: C, user_ids: [ID(200)] }, api);
    expect(will.note).toContain('may not be possible');
  });

  it('a teacher is not removed as an assistant', async () => {
    const { api } = classroomApi({ [`GET ${at}/staff`]: { results: [{ user_id: A, level: 'teacher' }] } });
    await expect(runTool('remove_assistant', { course_id: C, user_id: A }, api)).rejects.toThrow('no such assistant');
  });
});

it('groups: says who comes from where and who is left without one', async () => {
  const groups = {
    groups: [
      { id: ID(5), name: 'Red', members: [people[0]] },
      { id: ID(6), name: 'Blue', members: [people[1]] },
    ],
  };
  const answers = { [`GET ${at}`]: {}, [`GET ${at}/groups`]: { ...groups, ungrouped: [people[2]] }, PUT: { id: ID(5) } };
  const { api, writes } = classroomApi(answers);
  const { will } = await twice('set_group_members', { course_id: C, group_id: ID(5), user_ids: [B, D] }, api);
  expect(will).toMatchObject({
    group: 'Red',
    members: [
      { user_id: B, group_now: 'Blue' },
      { user_id: D, group_now: null },
    ],
    leaving: [{ user_id: A }],
  });
  expect(writes()).toEqual([['PUT', `/groups/${ID(5)}/members`, { user_ids: [B, D] }]]);
  await expect(runTool('delete_group', { course_id: C, group_id: ID(7) }, api)).rejects.toThrow('no such group');
});

it('join code: says that the one in use stops working', async () => {
  const { api } = classroomApi({
    [`GET ${at}`]: { join_code_enabled: true, join_code: 'OLD' },
    POST: { join_code_enabled: true, join_code: 'NEW' },
  });
  const { will, result } = await twice('create_join_code', { course_id: C }, api);
  expect(will).toMatchObject({ now: { join_code: 'OLD' } });
  expect(will.note).toContain('cannot be brought back');
  expect(result).toEqual({ join_code_enabled: true, join_code: 'NEW' });
});
