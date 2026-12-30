/**
 * Student numbers held in a course (SDD §22.69): when two are the same number, and what becomes of a conflict once only one member
 * is left holding the number.
 */
import { sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import { courseMembers, raw, type Statement } from '../../db';
import type { Env } from '../../env';
import { notInList } from '../../lib/sql';
import { notifyRosterChanged } from '../live/liveClient';

/** `numberKey` (lib/studentNo.ts) in SQL. The unique index `ux_cm_course_student_no` ignores letter case too. */
export const studentNoKeySql = (no: SQLWrapper | string | null): SQL => sql`UPPER(TRIM(${no}))`;

/**
 * The number a member without one asked for when joining, which somebody else held (SDD §22.69). Nothing once they have a number:
 * the previous Worker gives one without clearing this. For staff only.
 */
export const takenNoSql = sql<string | null>`CASE WHEN ${courseMembers.studentNo} IS NULL THEN ${courseMembers.studentNoTaken} END`;

/**
 * `lockCourse` (capacity.ts) for every course of `courses` (a SELECT of one column named course_id), in one order for every such
 * batch, so that two of them never wait for each other in a circle. First in the batch, before it holds any row.
 */
export const lockRosters = (courses: SQL): Statement =>
  raw(sql`SELECT pg_advisory_xact_lock(hashtextextended('roster:' || c.course_id, 0)) FROM (${courses} ORDER BY course_id) AS c`);

/** The courses where `userId` is an active holder of a number, for `lockRosters`. */
export const coursesWithNumberOf = (userId: string): SQL =>
  sql`SELECT course_id FROM course_members WHERE user_id = ${userId} AND status = 'active' AND student_no IS NOT NULL`;

/**
 * Whether the roster (a file, the school sync, staff) gave the member of row `m` their number. Not known for a row written before the
 * column was, or by the Worker before it: then an import row's number counts as the roster's.
 */
const fromRosterSql = (m: { fromRoster: SQLWrapper; joinedVia: SQLWrapper }): SQL =>
  sql`COALESCE(${m.fromRoster} = 1, ${m.joinedVia} = 'import')`;

/** The state of a number in conflict once nobody else holds it: the roster's is confirmed, a typed one is a claim staff still confirm. */
export const settledStateSql = (m: { fromRoster: SQLWrapper; joinedVia: SQLWrapper }): SQL =>
  sql`CASE WHEN ${fromRosterSql(m)} THEN 'confirmed' ELSE 'claimed' END`;

/** Whose number was settled by `settleConflicts`. */
export interface Settled {
  course_id: string;
  user_id: string;
}

/**
 * Ends the conflicts that only one active member is left in (`settledStateSql`).
 *
 * It looks at every conflict of the course, so one left behind earlier ends here too. The course must be locked first (`lockCourse`,
 * `lockRosters`), or two members leaving at once each see the other still there. In the same statement as the change (`oneWrite`),
 * which it cannot see, name the members who give up their number in `leaving`.
 */
export function settleConflicts(o: { course: SQL; leaving?: readonly string[] }): SQL {
  const leaving = o.leaving ?? [];
  return sql`UPDATE course_members m
      SET student_no_state = ${settledStateSql({ fromRoster: sql`m.student_no_from_roster`, joinedVia: sql`m.joined_via` })}
    WHERE m.course_id IN (${o.course}) AND m.status = 'active' AND m.student_no_state = 'conflict'
      AND ${notInList(sql`m.user_id`, leaving)}
      AND NOT EXISTS (SELECT 1 FROM course_members x
                       WHERE x.course_id = m.course_id AND x.status = 'active' AND x.user_id <> m.user_id
                         AND ${notInList(sql`x.user_id`, leaving)}
                         AND ${studentNoKeySql(sql`x.student_no`)} = ${studentNoKeySql(sql`m.student_no`)})`;
}

/** `settleConflicts` as a statement of its own, after the change in the same batch; its rows are `Settled`. */
export const settleConflictsStmt = (o: Parameters<typeof settleConflicts>[0]): Statement =>
  raw(sql`${settleConflicts(o)} RETURNING m.course_id, m.user_id`);

/** After the commit: the members whose number was settled hear it, and so do the staff of their courses. */
export async function tellSettled(env: Env, settled: readonly Settled[]): Promise<void> {
  const byCourse = new Map<string, string[]>();
  for (const s of settled) byCourse.set(s.course_id, [...(byCourse.get(s.course_id) ?? []), s.user_id]);
  await Promise.all([...byCourse].map(([cid, users]) => notifyRosterChanged(env, cid, { users })));
}
