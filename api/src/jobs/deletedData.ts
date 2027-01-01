/**
 * (A deleted course is now purged whole, rows and stored files, by jobs/purgeCourses.ts; the steps below still cover a deleted activity and any
 * course that purge has not reached yet.)
 * What goes once a teacher deletes an activity or a course (SDD §12.5, data retention). A course has no undo; an activity can be
 * restored for 30 days, but without what is listed here, which has no grace period. The next hourly cleanup removes: that activity's exam monitor events, signals, data state, per-question activity and lifted limits, its SEB page events and public-play guests (with their
 * answers), and, for a course, those of all its activities plus its learning alerts and private messages. Nothing here expires by age, archiving or
 * resetting an activity removes nothing, and no row of a registered account's answers, scores or attendance is touched.
 */
import { and, eq, inArray, isNotNull, like, notExists, notInArray, or, sql } from 'drizzle-orm';
import {
  activities,
  courses,
  examItemActivity,
  examMonitorBeats,
  examMonitorEvents,
  examMonitorSignals,
  examStudentRules,
  guests,
  responses,
  submissions,
  users,
  type Database,
  runBatch,
} from '../db';
import { POLICY } from '../lib/policy';
import { inList } from '../lib/sql';
import { LIVE } from '../services/activities/activities';

export const deletedCourseIds = (db: Database) => db.select({ id: courses.id }).from(courses).where(isNotNull(courses.deletedAt));

/**
 * Activities deleted themselves or with their course. One that is still live or settling (a deleted course closes its units in
 * the background) waits: the flush writes answers that reference the guests' users rows.
 */
export const deletedActivityIds = (db: Database) =>
  db
    .select({ id: activities.id })
    .from(activities)
    .where(
      and(
        notInArray(activities.status, [...LIVE]),
        or(isNotNull(activities.deletedAt), inArray(activities.courseId, deletedCourseIds(db))),
      ),
    );

/**
 * Delete the public-play guests of deleted activities, answered or not: their answers, then the guests and users rows.
 * A guest holding answers in an activity that still exists is kept whole.
 */
export async function purgeDeletedGuests(db: Database): Promise<{ n: number; more: boolean }> {
  const rows = await db
    .select({ id: guests.id })
    .from(guests)
    .where(
      and(
        inArray(guests.activityId, deletedActivityIds(db)),
        notExists(
          db
            .select({ x: sql`1` })
            .from(responses)
            .where(and(eq(responses.userId, guests.id), notInArray(responses.activityId, deletedActivityIds(db)))),
        ),
        notExists(
          db
            .select({ x: sql`1` })
            .from(submissions)
            .where(and(eq(submissions.userId, guests.id), notInArray(submissions.activityId, deletedActivityIds(db)))),
        ),
      ),
    )
    .limit(POLICY.CRON_BATCH_LIMIT + 1);
  const ids = rows.slice(0, POLICY.CRON_BATCH_LIMIT).map((r) => r.id);
  if (ids.length === 0) return { n: 0, more: false };
  // Children first (foreign keys); the e-mail pattern is a second guard that only synthetic guest accounts are removed.
  await runBatch(db, [
    db.delete(responses).where(inList(responses.userId, ids)),
    db.delete(submissions).where(inList(submissions.userId, ids)),
    db
      .delete(examMonitorEvents)
      .where(and(inArray(examMonitorEvents.activityId, deletedActivityIds(db)), inList(examMonitorEvents.userId, ids))),
    db
      .delete(examMonitorSignals)
      .where(and(inArray(examMonitorSignals.activityId, deletedActivityIds(db)), inList(examMonitorSignals.userId, ids))),
    db
      .delete(examMonitorBeats)
      .where(and(inArray(examMonitorBeats.activityId, deletedActivityIds(db)), inList(examMonitorBeats.userId, ids))),
    db
      .delete(examItemActivity)
      .where(and(inArray(examItemActivity.activityId, deletedActivityIds(db)), inList(examItemActivity.userId, ids))),
    db
      .delete(examStudentRules)
      .where(and(inArray(examStudentRules.activityId, deletedActivityIds(db)), inList(examStudentRules.userId, ids))),
    db.delete(guests).where(inList(guests.id, ids)),
    db.delete(users).where(and(inList(users.id, ids), like(users.email, 'guest-%@guest.invalid'))),
  ]);
  return { n: ids.length, more: rows.length > ids.length };
}
