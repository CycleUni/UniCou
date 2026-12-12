/**
 * Account self-deletion (SDD §22.15; App Store 5.1.1(v), UniBooks DELETE /auth/me). The personal data goes:
 * e-mail, name, password, sign-in methods, friends, own timetable, devices, links, sessions and the student number (in every course,
 * docs/05 G1). Course records
 * (answers, attendance, submissions) stay for the course's grades, under 「已刪除的使用者」. A primary teacher must
 * first delete their courses or hand them over, so no course is left without its owner.
 */
import { and, eq, isNull, or, sql } from 'drizzle-orm';
import {
  courseMembers,
  courses,
  createDb,
  deviceTokens,
  friendships,
  oneTimeTokens,
  personalTimetableEntries,
  refreshTokens,
  userIdentities,
  users,
} from '../../db';
import type { Env } from '../../env';
import { bumpVersion } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { audit, type RequestMeta } from '../admin/audit';
import { courseNs, userCoursesNs } from '../courses/courses';

export async function deleteAccount(env: Env, userId: string, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [{ n } = { n: 0 }] = await db
    .select({ n: sql<number>`COUNT(*)` })
    .from(courses)
    .where(and(eq(courses.ownerId, userId), isNull(courses.deletedAt)));
  if (n > 0) throw new AppError('auth.errDeleteOwnsCourses', { extra: { course_count: n } });
  const memberships = (
    await db
      .select({ c: courseMembers.courseId })
      .from(courseMembers)
      .where(and(eq(courseMembers.userId, userId), eq(courseMembers.status, 'active')))
  ).map((r) => r.c);
  const t = now();
  await db.batch([
    // G1: the student number goes in EVERY course the person was ever in (removed rows included), and those courses' stats / export
    // caches (keyed by stats_rev) are invalidated so no staff view or export shows it again. Set-based, one statement each.
    db
      .update(courses)
      .set({ statsRev: sql`${courses.statsRev} + 1` })
      .where(
        sql`${courses.id} IN (SELECT ${courseMembers.courseId} FROM ${courseMembers} WHERE ${courseMembers.userId} = ${userId} AND ${courseMembers.studentNo} IS NOT NULL)`,
      ),
    db.update(courseMembers).set({ studentNo: null, studentNoState: null }).where(eq(courseMembers.userId, userId)),
    db
      .update(courseMembers)
      .set({ status: 'removed', removedAt: t })
      .where(and(eq(courseMembers.userId, userId), eq(courseMembers.status, 'active'))),
    db.delete(userIdentities).where(eq(userIdentities.userId, userId)),
    db.delete(friendships).where(or(eq(friendships.userLo, userId), eq(friendships.userHi, userId))),
    db.delete(personalTimetableEntries).where(eq(personalTimetableEntries.userId, userId)),
    db.delete(deviceTokens).where(eq(deviceTokens.userId, userId)),
    db.delete(oneTimeTokens).where(eq(oneTimeTokens.userId, userId)),
    db.delete(refreshTokens).where(eq(refreshTokens.userId, userId)),
    db
      .update(users)
      .set({
        deletedAt: t,
        email: `deleted+${userId}@invalid.unicou`,
        displayName: '已刪除的使用者',
        defaultStudentNo: null,
        passwordHash: null,
        passwordParams: null,
        username: null,
        notifyPrefsJson: null,
        periodsJson: null,
        tokenVersion: sql`${users.tokenVersion} + 1`,
        updatedAt: t,
      })
      .where(and(eq(users.id, userId), isNull(users.deletedAt))),
  ]);
  await Promise.all([bumpVersion(env, userCoursesNs(userId)), ...memberships.map((cid) => bumpVersion(env, courseNs(cid)))]);
  await audit(env, {
    actorId: userId,
    action: 'account.delete',
    targetType: 'user',
    targetId: userId,
    details: { courses_left: memberships.length },
    ...meta,
  });
}
