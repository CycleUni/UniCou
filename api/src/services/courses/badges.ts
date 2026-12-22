/**
 * Counts on a course's tabs (SDD §22.24 addendum): what still waits for the member, read in one request when the
 * course opens and again after the member acts. Exams are counted by the App from the live channel (open exams).
 */
import { and, eq, gt, isNull, ne, sql } from 'drizzle-orm';
import { courseMembers, courseSeen, createDb, discussionReplies, discussionTopics, runBatch } from '../../db';
import type { Env } from '../../env';
import { now } from '../../lib/time';
import { unreadAcross } from '../announcements/announcements';
import { studentTodo } from '../assignments/assignments';
import { inviteSummary } from '../roster/invites';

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

export async function courseBadges(env: Env, courseId: string, userId: string, student: boolean): Promise<CourseBadges> {
  const db = createDb(env.UNICOU_DB);
  const t = discussionTopics;
  const r = discussionReplies;
  // Never opened: count from joining, so a new member does not start with the whole history as "new".
  const since = sql<number>`COALESCE(
    (SELECT ${courseSeen.seenAt} FROM ${courseSeen}
      WHERE ${courseSeen.userId} = ${userId} AND ${courseSeen.courseId} = ${courseId} AND ${courseSeen.tab} = 'discussions'),
    (SELECT ${courseMembers.createdAt} FROM ${courseMembers}
      WHERE ${courseMembers.userId} = ${userId} AND ${courseMembers.courseId} = ${courseId}),
    0)`;
  const [ann, topics, replies, todo] = await runBatch(db, [
    unreadAcross(db, [courseId], userId),
    db
      .select({ n: sql<number>`COUNT(*)` })
      .from(t)
      .where(and(eq(t.courseId, courseId), isNull(t.deletedAt), ne(t.authorId, userId), gt(t.createdAt, since))),
    db
      .select({ n: sql<number>`COUNT(*)` })
      .from(r)
      .innerJoin(t, eq(t.id, r.topicId))
      .where(and(eq(t.courseId, courseId), isNull(t.deletedAt), isNull(r.deletedAt), ne(r.authorId, userId), gt(r.createdAt, since))),
    studentTodo(db, [courseId], userId, now(), student ? BADGE_CAP : 0),
  ]);
  const cap = (n: number) => Math.min(n, BADGE_CAP);
  return {
    announcements: cap(ann[0]?.n ?? 0),
    assignments: student ? cap(todo.length) : null,
    discussions: cap((topics[0]?.n ?? 0) + (replies[0]?.n ?? 0)),
    invites_expiring: student ? null : cap((await inviteSummary(env, courseId)).expiring_soon),
  };
}

/** The member opened the discussion: everything up to now is seen. */
export async function markDiscussionsSeen(env: Env, courseId: string, userId: string): Promise<void> {
  const at = now();
  await createDb(env.UNICOU_DB)
    .insert(courseSeen)
    .values({ userId, courseId, tab: 'discussions', seenAt: at })
    .onConflictDoUpdate({ target: [courseSeen.userId, courseSeen.courseId, courseSeen.tab], set: { seenAt: at } });
}
