/**
 * Counts on a course's tabs (SDD §22.24 addendum): what still waits for the member, read in one request when the
 * course opens and again after the member acts. Exams are counted by the App from the live channel (open exams).
 */
import { and, eq, gt, isNull, ne, sql } from 'drizzle-orm';
import { courseMembers, courseSeen, createDb, discussionReplies, discussionTopics, type Database, type Statement } from '../../db';
import { nothing, readTogether, type Read } from '../../db/read';
import type { Env } from '../../env';
import { now } from '../../lib/time';
import { studentExamsRead } from '../activities/activities';
import { unreadAcross } from '../announcements/announcements';
import { studentTodo } from '../assignments/assignments';
import { inviteSummary } from '../roster/invites';
import { versionsRead } from '../../lib/cache';
import { SCHOOL_PERIODS_NS } from '../periods/periods';
import { courseNs, courseStaffRead, ownStudentNoRead } from './courses';
import { isStaffOf } from './membership';

/** A count is capped here (the App shows "9+" above 9). */
export const BADGE_CAP = 100;

export interface CourseBadges {
  announcements: number;
  /** Students: published assignments still open and not handed in. Staff: null (no count). */
  assignments: number | null;
  /** Topics and replies by others since the member last opened the discussion (or joined the course). */
  discussions: number;
  /** Staff: unclaimed invitations about to expire (the in-app reminder). Students: null. */
  invites_expiring: number | null;
}

const count = (statement: Statement): Read<number> => ({
  statements: [statement],
  of: ([rows]) => Math.min((rows as { n: number }[])[0]?.n ?? 0, BADGE_CAP),
});

/** Topics and replies by others since the member last opened the discussion. */
export function newDiscussionsRead(db: Database, courseId: string, userId: string): Read<number> {
  const t = discussionTopics;
  const r = discussionReplies;
  // Never opened: count from joining, so a new member does not start with the whole history as "new".
  const since = sql<number>`COALESCE(
    (SELECT ${courseSeen.seenAt} FROM ${courseSeen}
      WHERE ${courseSeen.userId} = ${userId} AND ${courseSeen.courseId} = ${courseId} AND ${courseSeen.tab} = 'discussions'),
    (SELECT ${courseMembers.createdAt} FROM ${courseMembers}
      WHERE ${courseMembers.userId} = ${userId} AND ${courseMembers.courseId} = ${courseId}),
    0)`;
  // Counted topic by topic: joined, Postgres read every reply of every course to find this one's.
  const replies = sql`(SELECT COUNT(*) FROM ${discussionReplies}
    WHERE ${eq(r.topicId, t.id)} AND ${isNull(r.deletedAt)} AND ${ne(r.authorId, userId)} AND ${gt(r.createdAt, since)})`;
  return count(
    db
      .select({
        n: sql<number>`COALESCE(SUM(${replies} + CASE WHEN ${ne(t.authorId, userId)} AND ${gt(t.createdAt, since)} THEN 1 ELSE 0 END), 0)::bigint`,
      })
      .from(t)
      .where(and(eq(t.courseId, courseId), isNull(t.deletedAt))),
  );
}

/** Read for a member of either role (it may ride the sign-in check, before the role is known); the answer is made for one. */
export function courseBadges(db: Database, courseId: string, userId: string): Read<(student: boolean) => CourseBadges> {
  const { statements, of } = readTogether({
    announcements: count(unreadAcross(db, [courseId], userId)),
    discussions: newDiscussionsRead(db, courseId, userId),
    todo: count(db.select({ n: sql<number>`COUNT(*)` }).from(studentTodo(db, [courseId], userId, now(), BADGE_CAP).as('todo'))),
    invites: inviteSummary(db, courseId, isStaffOf(courseId, userId)),
  });
  return {
    statements,
    of: (rows) => {
      const { announcements, discussions, todo, invites } = of(rows);
      return (student) => ({
        announcements,
        assignments: student ? todo : null,
        discussions,
        invites_expiring: student ? null : Math.min(invites.expiring_soon, BADGE_CAP),
      });
    },
  };
}

/**
 * What GET /courses/{cid} reads live beside its cached detail, whatever the role; `open`: the tab counts too, and with
 * `examsSince` the exams of the live tab.
 */
export function coursePageRead(db: Database, courseId: string, userId: string, open: boolean, examsSince?: number) {
  return readTogether({
    versions: versionsRead(db, [courseNs(courseId), SCHOOL_PERIODS_NS]),
    staff: courseStaffRead(db, courseId, userId),
    own: ownStudentNoRead(db, courseId, userId),
    badges: open ? courseBadges(db, courseId, userId) : nothing(null),
    exams: open && examsSince !== undefined ? studentExamsRead(db, courseId, userId, examsSince) : nothing(null),
  });
}

/** The member opened the discussion: everything up to now is seen. Only needed when `newDiscussionsRead` found something. */
export async function markDiscussionsSeen(env: Env, courseId: string, userId: string): Promise<void> {
  const at = now();
  await createDb(env.UNICOU_DB)
    .insert(courseSeen)
    .values({ userId, courseId, tab: 'discussions', seenAt: at })
    .onConflictDoUpdate({ target: [courseSeen.userId, courseSeen.courseId, courseSeen.tab], set: { seenAt: at } });
}
