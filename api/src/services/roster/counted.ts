/**
 * Whose work counts (SDD §22.43). An auditing student is an ordinary active `student` member with `auditing` set: they answer,
 * check in and hand in like anyone else, and no scoring statistic, grade, alert or grade export includes them.
 *
 * EVERY statistic, grade component, alert or export over "the class" MUST use one of these instead of
 * `course_role = 'student' AND status = 'active'`. Operational lists (taking attendance, draws, groups, make-up
 * windows, the grading queue) keep the plain filter: an auditing student is in the room.
 */
// The conditions are plain SQL builders over the schema and live in db/queries; re-exported here so the services keep one import.
export { attributedResponses, countedResponse, countedStudents, frozenFlag, GUESTS_SHOWN, notAuditor } from '../../db/queries/members';
