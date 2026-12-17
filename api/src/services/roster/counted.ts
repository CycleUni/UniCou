/**
 * Whose work counts (SDD §22.43). A 試聽生 is an ordinary active `student` member with `auditing` set: they answer,
 * check in and hand in like anyone else, and no scoring statistic, grade, alert or grade export includes them.
 *
 * EVERY statistic, grade component, alert or export over "the class" MUST use one of these instead of
 * `course_role = 'student' AND status = 'active'`. Operational lists (taking attendance, draws, groups, make-up
 * windows, the grading queue) keep the plain filter: a 試聽生 is in the room.
 */
import { and, eq, isNotNull, or, sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import { courseMembers, createDb } from '../../db';
import type { Env } from '../../env';

/** The students of the course whose work counts, as a WHERE on course_members. */
export const countedStudents = (courseId: string | SQLWrapper): SQL =>
  and(
    eq(courseMembers.courseId, courseId),
    eq(courseMembers.courseRole, 'student'),
    eq(courseMembers.status, 'active'),
    eq(courseMembers.auditing, false),
  ) as SQL;

/**
 * True unless `userId` is a 試聽生 of the course — for filtering answers, hand-ins and reviews by who wrote them.
 * (Removed students keep counting where they did before: only the auditing flag excludes.)
 */
export const notAuditor = (courseId: string | SQLWrapper, userId: SQLWrapper): SQL =>
  sql`NOT EXISTS (SELECT 1 FROM course_members au WHERE au.course_id = ${courseId} AND au.user_id = ${userId} AND au.auditing = 1)`;

/** SQL: 1 while the course's roster is frozen, for writes that must decide inside the statement. */
export const frozenFlag = (cid: string) =>
  sql<boolean>`(CASE WHEN EXISTS (SELECT 1 FROM roster_freezes rf WHERE rf.course_id = ${cid} AND rf.unfrozen_at IS NULL) THEN 1 ELSE 0 END)`;

/** notAuditor for `responses`: a group's answer is the group's, whoever sent it. */
export const countedResponse = (courseId: string, groupId: SQLWrapper, userId: SQLWrapper): SQL =>
  or(isNotNull(groupId), notAuditor(courseId, userId)) as SQL;

/**
 * `SELECT u, <columns>` over the answers of each activity's current run (`responses r` JOIN `activities a`), a group's
 * answer attributed to every member the group had then (activity_group_snapshots), so `u` is whose answer it counts as.
 */
export const attributedResponses = (columns: SQL, where: SQL): SQL => sql`
  SELECT COALESCE(g.user_id, r.user_id) AS u, ${columns}
  FROM responses r
  JOIN activities a ON a.id = r.activity_id AND a.run_no = r.run_no
  LEFT JOIN activity_group_snapshots g ON r.group_id IS NOT NULL AND g.activity_id = r.activity_id
    AND g.run_no = r.run_no AND g.group_id = r.group_id
  WHERE ${where}`;

/** The course's 試聽生, for filtering rows that are already in memory. */
export async function auditorIds(env: Env, courseId: string): Promise<Set<string>> {
  const rows = await createDb(env.UNICOU_DB)
    .select({ id: courseMembers.userId })
    .from(courseMembers)
    .where(and(eq(courseMembers.courseId, courseId), eq(courseMembers.auditing, true)));
  return new Set(rows.map((r) => r.id));
}
