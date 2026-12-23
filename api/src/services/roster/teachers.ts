/**
 * Co-teachers (SDD §22.14). A course may have several teachers (course_role `owner`, same rights everywhere);
 * `courses.owner_id` is the primary teacher. Levels, highest first:
 *  - primary teacher: everything, and only they delete the course or remove another teacher;
 *  - teacher (co-teacher): everything else — content, roster, TAs, settings, archiving, adding teachers;
 *  - TA: the existing staff rights (no TAs, teachers, archive or delete).
 * Teachers are added by the e-mail of an existing teacher account (no account is created here). An active TA of
 * the course is promoted in place; a removed staff seat is reactivated; a student seat is never turned into staff.
 * At most COURSE_STAFF_MAX staff in all (SDD §22.73); promoting a TA adds nobody and is never refused.
 */
import { and, eq, inArray, sql } from 'drizzle-orm';
import { courseMembers, courses, createDb, users, runBatch } from '../../db';
import type { Env } from '../../env';
import { bumpVersions } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { findUserByEmail, normaliseEmail } from '../accounts/users';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { courseNs, userCoursesNs } from '../courses/courses';
import { liveStub, notifyRosterChanged } from '../live/liveClient';
import { lockCourse, staffBatch, staffGuard } from './capacity';
import { membershipOf } from './members';

export interface StaffJson {
  user_id: string;
  display_name: string;
  email: string;
  /** `teacher` (course_role owner) or `ta`. */
  level: 'primary' | 'teacher' | 'ta';
  added_at: number;
}

/** GET /courses/{cid}/staff: every active teacher and TA, primary first, then teachers, then TAs. */
export async function listStaff(env: Env, cid: string): Promise<{ results: StaffJson[] }> {
  const db = createDb(env.UNICOU_DB);
  const rows = await db
    .select({
      user_id: courseMembers.userId,
      role: courseMembers.courseRole,
      display_name: users.displayName,
      email: users.email,
      added_at: courseMembers.createdAt,
      owner_id: courses.ownerId,
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .innerJoin(courses, eq(courses.id, courseMembers.courseId))
    .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.status, 'active'), inArray(courseMembers.courseRole, ['owner', 'ta'])))
    .orderBy(courseMembers.createdAt, courseMembers.userId);
  const rank = { primary: 0, teacher: 1, ta: 2 } as const;
  const results = rows
    .map((r): StaffJson => ({
      user_id: r.user_id,
      display_name: r.display_name,
      email: r.email,
      level: r.role === 'ta' ? 'ta' : r.user_id === r.owner_id ? 'primary' : 'teacher',
      added_at: r.added_at,
    }))
    .sort((a, b) => rank[a.level] - rank[b.level]);
  return { results };
}

export async function addTeacher(
  env: Env,
  cid: string,
  actorId: string,
  rawEmail: string,
  meta: RequestMeta,
): Promise<{ teacher: StaffJson; already_member: boolean }> {
  const user = await findUserByEmail(env, normaliseEmail(rawEmail));
  if (user === null || user.is_banned === 1) throw new AppError('teachers.errNoAccount');
  if (user.role !== 'teacher') throw new AppError('teachers.errNotTeacher');
  const existing = await membershipOf(env, cid, user.id);
  const already = existing?.status === 'active' && existing.course_role === 'owner';
  if (!already) {
    if (existing !== null && existing.course_role === 'student') throw new AppError('tas.errNotEligible');
    const db = createDb(env.UNICOU_DB);
    const t = now();
    await staffBatch(db, [
      lockCourse(cid),
      staffGuard(cid, user.id),
      db
        .insert(courseMembers)
        .values({ courseId: cid, userId: user.id, courseRole: 'owner', joinedVia: 'invite', status: 'active', createdAt: t })
        .onConflictDoUpdate({
          target: [courseMembers.courseId, courseMembers.userId],
          // A TA of this course (active or removed) or a removed teacher becomes an active teacher.
          set: { courseRole: 'owner', status: 'active', removedAt: null },
          setWhere: sql`${courseMembers.courseRole} IN ('ta', 'owner')`,
        }),
      auditInsert(db, { actorId, courseId: cid, action: 'course.teacher_add', targetType: 'user', targetId: user.id, ...meta }),
    ]);
    await bumpVersions(env, [userCoursesNs(user.id), courseNs(cid)]);
    // A promoted TA's open sockets still carry the TA role: make them reconnect as a teacher.
    if (existing?.course_role === 'ta') await kickMember(env, cid, user.id, 4001);
    await notifyRosterChanged(env, cid);
  }
  const { results } = await listStaff(env, cid);
  const teacher = results.find((r) => r.user_id === user.id);
  if (teacher === undefined) throw new AppError('common.errInternal');
  return { teacher, already_member: already };
}

/**
 * DELETE /courses/{cid}/teachers/{uid}: the primary teacher removes a co-teacher, or a co-teacher leaves.
 * The primary teacher can never be removed here (the course would have no owner).
 */
export async function removeTeacher(
  env: Env,
  cid: string,
  actor: { id: string; primary: boolean },
  userId: string,
  meta: RequestMeta,
): Promise<void> {
  if (!actor.primary && actor.id !== userId) throw new AppError('courses.errPrimaryOnly');
  const db = createDb(env.UNICOU_DB);
  const [course] = await db.select({ owner_id: courses.ownerId }).from(courses).where(eq(courses.id, cid)).limit(1);
  if (course?.owner_id === userId) throw new AppError('teachers.errPrimary');
  const existing = await membershipOf(env, cid, userId);
  if (existing === null || existing.course_role !== 'owner') throw new AppError('common.errNotFound');
  if (existing.status === 'removed') return;
  await runBatch(db, [
    db
      .update(courseMembers)
      .set({ status: 'removed', removedAt: now() })
      .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.userId, userId), eq(courseMembers.courseRole, 'owner'))),
    auditInsert(db, { actorId: actor.id, courseId: cid, action: 'course.teacher_remove', targetType: 'user', targetId: userId, ...meta }),
  ]);
  await bumpVersions(env, [userCoursesNs(userId), courseNs(cid)]);
  await notifyRosterChanged(env, cid, { users: [userId], kick: [userId] });
}

export async function kickMember(env: Env, cid: string, userId: string, code: 4001 | 4003): Promise<void> {
  try {
    await liveStub(env, cid).kick({ userId, code });
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'live.kick_failed', course_id: cid, err: String(e) }));
  }
}
