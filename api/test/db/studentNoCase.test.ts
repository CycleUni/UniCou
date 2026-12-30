/// <reference types="vite/client" />
/** 0038_student_no_case.sql over a table that already holds one number in two letter cases (SDD §22.69). */
import { expect, it } from 'vitest';
import migration from '../../src/db/migrations/0038_student_no_case.sql?raw';
import { d1, withClient } from '../pg';
import { addMember, createCourse, createUser } from '../helpers/fixtures';

it('puts such pairs in conflict, touches nothing else, and the index builds', async () => {
  const teacher = await createUser({ role: 'teacher' });
  const [cid, elsewhere] = [await createCourse(teacher), await createCourse(teacher)];
  // As before 0038: the index tells the two cases apart.
  const where = `WHERE status = 'active' AND student_no IS NOT NULL AND student_no_state IS DISTINCT FROM 'conflict'`;
  await withClient((sql) =>
    sql.unsafe(
      `DROP INDEX ux_cm_course_student_no; CREATE UNIQUE INDEX ux_cm_course_student_no ON course_members (course_id, student_no) ${where}`,
    ),
  );
  let seat = 0;
  const student = async (course: string, no: string, state: string | null, status = 'active') => {
    const u = await createUser();
    await addMember(course, u, 'student', ++seat);
    await d1
      .prepare(
        `UPDATE course_members SET student_no = ?, student_no_state = ?, status = ?, removed_at = ? WHERE course_id = ? AND user_id = ?`,
      )
      .bind(no, state, status, status === 'removed' ? 1 : null, course, u.id)
      .run();
    return async () => {
      const m = await d1
        .prepare(`SELECT student_no, student_no_state FROM course_members WHERE course_id = ? AND user_id = ?`)
        .bind(course, u.id)
        .first<{ student_no: string; student_no_state: string | null }>();
      return [m?.student_no, m?.student_no_state];
    };
  };
  const all = [
    await student(cid, 'b1', 'claimed'),
    await student(cid, 'B1', 'confirmed'),
    await student(cid, 'c1', null),
    await student(cid, 'C1', 'conflict'),
    await student(cid, 'd1', 'claimed'),
    await student(cid, 'D1', 'confirmed', 'removed'),
    await student(elsewhere, 'B1', 'confirmed'),
  ];

  await withClient((sql) => sql.begin((tx) => tx.unsafe(migration)));

  expect(await Promise.all(all.map((read) => read()))).toEqual([
    ['b1', 'conflict'],
    ['B1', 'conflict'],
    ['c1', 'conflict'],
    ['C1', 'conflict'],
    ['d1', 'claimed'],
    ['D1', 'confirmed'],
    ['B1', 'confirmed'],
  ]);
  await expect(student(cid, 'D1', 'claimed')).rejects.toMatchObject({ constraint_name: 'ux_cm_course_student_no' });
});
