/**
 * How a statistic finds the rows of ONE course. `responses` and `attendance_records` hold every course's rows and are indexed by
 * activity / sheet, not by course; joined to the course's activities alone, Postgres expects many more rows than there are and
 * reads the whole table. An `= ANY(ARRAY(SELECT …))` condition is worked out first and then used on the index. These conditions only narrow what is read: the
 * joins and filters of each statement still decide what counts.
 */
import { sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import { activities } from '../../db';

/** `activityId` is a closed, non-deleted activity of the course. */
export const inClosedActivities = (activityId: SQLWrapper, courseId: string): SQL =>
  sql`${activityId} = ANY(ARRAY(SELECT ca.id FROM activities ca
        WHERE ca.course_id = ${courseId} AND ca.status = 'closed' AND ca.deleted_at IS NULL))`;

/** `attendanceId` is a closed, non-deleted sheet of the course. */
export const inClosedSheets = (attendanceId: SQLWrapper, courseId: string): SQL =>
  sql`${attendanceId} = ANY(ARRAY(SELECT cs.id FROM attendance_sessions cs
        WHERE cs.course_id = ${courseId} AND cs.status = 'closed' AND cs.deleted_at IS NULL))`;

/** The answers (`responses.id`) that can count for one student: the ones they sent, and the ones of the groups they were in. */
export const inAnswersOf = (responseId: SQLWrapper, courseId: string, userId: string): SQL =>
  sql`${responseId} = ANY(ARRAY(
        SELECT mr.id FROM responses mr WHERE mr.user_id = ${userId}
        UNION ALL
        SELECT gr.id FROM activity_group_snapshots gs
          JOIN responses gr ON gr.activity_id = gs.activity_id AND gr.run_no = gs.run_no AND gr.group_id = gs.group_id
          WHERE gs.user_id = ${userId} AND ${inClosedActivities(sql.raw('gs.activity_id'), courseId)}))`;

/**
 * Whether a student may know how many answers of the activity were right: of an exam only once it settled and its results are
 * published, and never when its `review` keeps that (SDD §22.94). Only an exam's settings are read as JSON.
 */
export const keyShown: SQL = sql`(CASE WHEN ${activities.kind} = 'exam' THEN ${activities.revealed} = 1 AND ${activities.status} = 'closed'
  AND COALESCE(${activities.settingsJson}::jsonb->>'review', 'full') = 'full' ELSE TRUE END)`;

/** `countedResponse` (roster/counted.ts) with the auditors read once instead of looked up for every answer. */
export const countedAnswer = (courseId: string, groupId: SQLWrapper, userId: SQLWrapper, fromGuest: SQLWrapper): SQL =>
  sql`(${fromGuest} = 0 AND (${groupId} IS NOT NULL OR ${userId} <> ALL(ARRAY(SELECT au.user_id FROM course_members au
        WHERE au.course_id = ${courseId} AND au.auditing = 1))))`;
