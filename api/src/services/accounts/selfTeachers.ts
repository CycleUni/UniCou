/**
 * Teachers who made themselves one (TEACHER_REVIEW=0, SDD §22.108). A row in `self_teachers` means "not proven yet"; whatever proves the
 * person deletes it: the school (sign-in, roster, staff mail domain), a reviewer, an admin, or a course of their own. Whoever still
 * has a row after SELF_TEACHER_UNUSED_AFTER goes back to student (jobs/selfTeacherExpiry.ts).
 */
import { eq, sql, type SQL } from 'drizzle-orm';
import { selfTeachers, type Database } from '../../db';

/** The person is confirmed as a teacher, or is none any more. In a batch it comes after the write to their `users` row, as the job locks the two. */
export const settleSelfTeacher = (db: Database, userId: string) => db.delete(selfTeachers).where(eq(selfTeachers.userId, userId));

/**
 * They own or co-teach a course that is not a sample, in any state. A co-teacher who was removed since counts too: they have taught,
 * and somebody else trusted them with a course.
 */
export const hasTaught = (userId: SQL): SQL => sql`(
  EXISTS (SELECT 1 FROM courses c WHERE c.owner_id = ${userId} AND c.is_sample = 0)
  OR EXISTS (SELECT 1 FROM course_members m JOIN courses c ON c.id = m.course_id
              WHERE m.user_id = ${userId} AND m.course_role = 'owner' AND c.is_sample = 0))`;

/** The teachers of course `cid` have taught: before its rows go for good, which can be before the daily job has seen the course. */
export const settleTeachersOf = (cid: string): SQL => sql`DELETE FROM self_teachers WHERE user_id IN (
  SELECT c.owner_id FROM courses c WHERE c.id = ${cid} AND c.is_sample = 0
  UNION SELECT m.user_id FROM course_members m JOIN courses c ON c.id = m.course_id
         WHERE c.id = ${cid} AND c.is_sample = 0 AND m.course_role = 'owner')`;

/**
 * For a merge of `other` into `me`, before either role changes. If one of the two is a confirmed teacher, so is the person. If `me` becomes a
 * teacher only through `other`, the row moves, without its notice, which went to an inbox that goes. Not onto a global TA: an admin made them
 * that, and going back to student would take it away.
 */
export const mergeSelfTeachers = (me: string, other: string): SQL[] => [
  sql`DELETE FROM self_teachers WHERE user_id IN (${me}, ${other}) AND EXISTS (
        SELECT 1 FROM users u WHERE u.id IN (${me}, ${other}) AND u.role = 'teacher'
           AND NOT EXISTS (SELECT 1 FROM self_teachers s WHERE s.user_id = u.id))`,
  sql`INSERT INTO self_teachers (user_id, since)
      SELECT m.id, s.since FROM self_teachers s JOIN users o ON o.id = s.user_id AND o.role = 'teacher'
        JOIN users m ON m.id = ${me} AND m.role = 'student'
       WHERE s.user_id = ${other}
      ON CONFLICT (user_id) DO UPDATE SET since = excluded.since, notified_at = NULL`,
  sql`DELETE FROM self_teachers WHERE user_id = ${other}`,
];
