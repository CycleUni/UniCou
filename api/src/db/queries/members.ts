/**
 * Whose work counts (SDD §22.43), as SQL conditions shared by the services (stats, grades, alerts, exports, attendance, assignments, peer). An auditing student is an ordinary active `student` member with `auditing` set: they answer,
 * check in and hand in like anyone else, and no scoring statistic, grade, alert or grade export includes them.
 *
 * EVERY statistic, grade component, alert or export over "the class" MUST use one of these instead of
 * `course_role = 'student' AND status = 'active'`. Operational lists (taking attendance, draws, groups, make-up
 * windows, the grading queue) keep the plain filter: an auditing student is in the room.
 */
import { and, eq, isNotNull, or, sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import { courseMembers } from '../schema';

/** The students of the course whose work counts, as a WHERE on course_members. */
export const countedStudents = (courseId: string | SQLWrapper): SQL =>
  and(
    eq(courseMembers.courseId, courseId),
    eq(courseMembers.courseRole, 'student'),
    eq(courseMembers.status, 'active'),
    eq(courseMembers.auditing, false),
  ) as SQL;

/**
 * True unless `userId` is an auditing student of the course — for filtering answers, hand-ins and reviews by who wrote them.
 * (Removed students keep counting where they did before: only the auditing flag excludes.)
 */
export const notAuditor = (courseId: string | SQLWrapper, userId: SQLWrapper): SQL =>
  sql`NOT EXISTS (SELECT 1 FROM course_members au WHERE au.course_id = ${courseId} AND au.user_id = ${userId} AND au.auditing = 1)`;

/** SQL: 1 while the course's roster is frozen, for writes that must decide inside the statement. */
export const frozenFlag = (cid: string) =>
  sql<boolean>`(CASE WHEN EXISTS (SELECT 1 FROM roster_freezes rf WHERE rf.course_id = ${cid} AND rf.unfrozen_at IS NULL) THEN 1 ELSE 0 END)`;

/**
 * For `countedResponse` only: the reader is the one question itself (its result, its list of answers), where an answer given
 * as a guest shows like any other. Everything that adds up to a person's or a class's figure passes `responses.fromGuest`.
 */
export const GUESTS_SHOWN = 'guests shown';

/**
 * notAuditor for `responses` (a group's answer is the group's, whoever sent it), leaving out answers given as a guest
 * (SDD §22.115) unless the reader says `GUESTS_SHOWN`.
 */
export const countedResponse = (
  courseId: string | SQLWrapper,
  groupId: SQLWrapper,
  userId: SQLWrapper,
  fromGuest: SQLWrapper | typeof GUESTS_SHOWN,
): SQL => {
  const counted = or(isNotNull(groupId), notAuditor(courseId, userId)) as SQL;
  return fromGuest === GUESTS_SHOWN ? counted : sql`(${fromGuest} = 0 AND ${counted})`;
};

/**
 * `SELECT u, <columns>` over the answers of each activity's current run (`responses r` JOIN `activities a`), a group's
 * answer attributed to every member the group had then (activity_group_snapshots), so `u` is whose answer it counts as.
 * Answers given as a guest are never among them (SDD §22.115).
 */
export const attributedResponses = (columns: SQL, where: SQL): SQL => sql`
  SELECT COALESCE(g.user_id, r.user_id) AS u, ${columns}
  FROM responses r
  JOIN activities a ON a.id = r.activity_id AND a.run_no = r.run_no
  LEFT JOIN activity_group_snapshots g ON r.group_id IS NOT NULL AND g.activity_id = r.activity_id
    AND g.run_no = r.run_no AND g.group_id = r.group_id
  WHERE r.from_guest = 0 AND (${where})`;
