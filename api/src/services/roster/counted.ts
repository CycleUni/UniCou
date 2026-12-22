/**
 * Whose work counts (SDD §22.43). An auditing student is an ordinary active `student` member with `auditing` set: they answer,
 * check in and hand in like anyone else, and no scoring statistic, grade, alert or grade export includes them.
 *
 * EVERY statistic, grade component, alert or export over "the class" MUST use one of these instead of
 * `course_role = 'student' AND status = 'active'`. Operational lists (taking attendance, draws, groups, make-up
 * windows, the grading queue) keep the plain filter: an auditing student is in the room.
 */
import { and, eq } from 'drizzle-orm';
import { courseMembers, createDb } from '../../db';
import type { Env } from '../../env';

// The conditions are plain SQL builders over the schema and live in db/queries; re-exported here so the services keep one import.
export { attributedResponses, countedResponse, countedStudents, frozenFlag, notAuditor } from '../../db/queries/members';

/** The course's auditing students, for filtering rows that are already in memory. */
export async function auditorIds(env: Env, courseId: string): Promise<Set<string>> {
  const rows = await createDb(env.UNICOU_DB)
    .select({ id: courseMembers.userId })
    .from(courseMembers)
    .where(and(eq(courseMembers.courseId, courseId), eq(courseMembers.auditing, true)));
  return new Set(rows.map((r) => r.id));
}
