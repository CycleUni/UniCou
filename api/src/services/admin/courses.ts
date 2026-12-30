/**
 * Admin course views (docs/04-admin.md §4.2). Metadata and counts only: no join codes, no student data.
 * `schoolId` confines a school admin to their school's courses (courseScope.ts; null = every school); a course
 * outside it is 404 like a missing one.
 */
import { and, desc, eq, isNotNull, isNull, lt, or, sql, type SQL } from 'drizzle-orm';
import { activities, assignments, attendanceSessions, courseMembers, courses, createDb, users, type Database, runBatch } from '../../db';
import type { Env } from '../../env';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { bumpVersions } from '../../lib/cache';
import { now } from '../../lib/time';
import { findUserByEmail, normaliseEmail } from '../accounts/users';
import { bumpMemberCourseLists, courseNs, userCoursesNs } from '../courses/courses';
import { setCourseArchived } from '../courses/lifecycle';
import { lockCourse, staffBatch, staffGuard } from '../roster/capacity';
import { membershipOf } from '../roster/members';
import { kickMember } from '../roster/teachers';
import { notifyRosterChanged } from '../live/liveClient';
import { auditInsert, type RequestMeta } from './audit';
import { courseOfSchool } from './courseScope';

interface CourseRow {
  id: string;
  title: string;
  semester: string | null;
  owner_id: string;
  owner_name: string;
  owner_email: string;
  owner_deleted_at: number | null;
  archived_at: number | null;
  created_at: number;
  student_count: number;
  ta_count: number;
}

const toAdminCourse = (r: CourseRow) => ({
  id: r.id,
  title: r.title,
  semester: r.semester,
  /** `deleted`: the primary teacher deleted their account; a platform admin assigns a new one (SDD §22.39). */
  owner: { id: r.owner_id, display_name: r.owner_name, email: r.owner_email, deleted: r.owner_deleted_at !== null },
  archived: r.archived_at !== null,
  archived_at: r.archived_at,
  student_count: r.student_count,
  ta_count: r.ta_count,
  created_at: r.created_at,
});

const memberCount = (role: 'student' | 'ta') =>
  sql<number>`(SELECT COUNT(*) FROM ${courseMembers} WHERE ${courseMembers.courseId} = ${courses.id} AND ${courseMembers.status} = 'active' AND ${courseMembers.courseRole} = ${role})`;

/** `courses c JOIN users u` with the CourseRow shape. The two counts differ only in a bound value, so they carry aliases. */
function adminCourseQuery(db: Database) {
  return db
    .select({
      id: courses.id,
      title: courses.title,
      semester: courses.semester,
      owner_id: courses.ownerId,
      owner_deleted_at: courses.ownerDeletedAt,
      archived_at: courses.archivedAt,
      created_at: courses.createdAt,
      owner_name: users.displayName,
      owner_email: users.email,
      student_count: memberCount('student').as('student_count'),
      ta_count: memberCount('ta').as('ta_count'),
    })
    .from(courses)
    .innerJoin(users, eq(users.id, courses.ownerId));
}

const likeEscape = (s: string): string => s.replace(/[\\%_]/g, (m) => `\\${m}`);

export async function listAdminCourses(
  env: Env,
  q: { q?: string | undefined; archived?: boolean | undefined; cursor?: Cursor | undefined; limit: number },
  schoolId: string | null,
): Promise<Page<ReturnType<typeof toAdminCourse>>> {
  const where: (SQL | undefined)[] = [isNull(courses.deletedAt)];
  if (schoolId !== null) where.push(courseOfSchool(sql`courses`, schoolId));
  if (q.archived !== undefined) where.push(q.archived ? isNotNull(courses.archivedAt) : isNull(courses.archivedAt));
  if (q.q) {
    const pat = `%${likeEscape(q.q.toLowerCase())}%`;
    where.push(
      sql`(lower(${courses.title}) LIKE ${pat} ESCAPE '\\' OR lower(${users.displayName}) LIKE ${pat} ESCAPE '\\' OR ${users.email} LIKE ${pat} ESCAPE '\\')`,
    );
  }
  if (q.cursor) {
    const { k, id } = q.cursor;
    where.push(or(lt(courses.createdAt, sql`${k}`), and(eq(courses.createdAt, sql`${k}`), lt(courses.id, id))));
  }
  const results: CourseRow[] = await adminCourseQuery(createDb(env.UNICOU_DB))
    .where(and(...where))
    .orderBy(desc(courses.createdAt), desc(courses.id))
    .limit(q.limit + 1);
  return toPage(results, q.limit, (r) => r.created_at, toAdminCourse);
}

export async function getAdminCourse(env: Env, cid: string, schoolId: string | null) {
  const db = createDb(env.UNICOU_DB);
  const count = sql<number>`COUNT(*)`;
  const [[row], acts, atts, hw] = await runBatch(db, [
    adminCourseQuery(db)
      .where(and(eq(courses.id, cid), isNull(courses.deletedAt), courseOfSchool(sql`courses`, schoolId)))
      .limit(1),
    db
      .select({ n: count })
      .from(activities)
      .where(and(eq(activities.courseId, cid), isNull(activities.deletedAt))),
    db
      .select({ n: count })
      .from(attendanceSessions)
      .where(and(eq(attendanceSessions.courseId, cid), isNull(attendanceSessions.deletedAt))),
    db
      .select({ n: count })
      .from(assignments)
      .where(and(eq(assignments.courseId, cid), isNull(assignments.deletedAt))),
  ]);
  if (!row) throw new AppError('common.errNotFound');
  const n = (r: { n: number }[]): number => r[0]?.n ?? 0;
  return { ...toAdminCourse(row), counts: { activities: n(acts), attendance_sessions: n(atts), assignments: n(hw) } };
}

/** Idempotent like the owner endpoint. The owner-view JSON it returns is discarded (it carries the join code). */
export async function setAdminCourseArchived(
  env: Env,
  cid: string,
  archived: boolean,
  actor: { id: string; schoolId: string | null },
  meta: RequestMeta,
) {
  await getAdminCourse(env, cid, actor.schoolId);
  await setCourseArchived(env, cid, 'student', archived, actor.id, meta);
  return getAdminCourse(env, cid, actor.schoolId);
}

/**
 * POST /admin/courses/{cid}/teacher (platform admins, SDD §22.39): a new primary teacher for a course whose teacher
 * deleted their account. Same rules as adding a co-teacher: an existing teacher account, never someone who is a student
 * of the course; a TA or co-teacher is promoted. A full course (COURSE_STAFF_MAX) takes someone
 * already on its staff; one with no teacher left takes anyone, or nobody could ever run it again. The course stays archived; the new teacher decides when to reopen it.
 */
export async function assignCourseTeacher(env: Env, cid: string, actorId: string, rawEmail: string, meta: RequestMeta) {
  const course = await getAdminCourse(env, cid, null);
  if (!course.owner.deleted) throw new AppError('courses.errOwnerActive');
  const user = await findUserByEmail(env, normaliseEmail(rawEmail));
  if (user === null || user.is_banned === 1 || user.is_active === 0) throw new AppError('teachers.errNoAccount');
  if (user.role !== 'teacher') throw new AppError('teachers.errNotTeacher');
  const existing = await membershipOf(env, cid, user.id);
  if (existing?.course_role === 'student') throw new AppError('tas.errNotEligible');
  const db = createDb(env.UNICOU_DB);
  const t = now();
  await staffBatch(db, [
    lockCourse(cid),
    staffGuard(cid, user.id, { ifTaught: true }),
    // The member before the course, as whoever changes a class list takes them.
    db
      .insert(courseMembers)
      .values({ courseId: cid, userId: user.id, courseRole: 'owner', joinedVia: 'invite', status: 'active', createdAt: t })
      .onConflictDoUpdate({
        target: [courseMembers.courseId, courseMembers.userId],
        set: { courseRole: 'owner', status: 'active', removedAt: null },
        setWhere: sql`${courseMembers.courseRole} IN ('ta', 'owner')`,
      }),
    db
      .update(courses)
      .set({ ownerId: user.id, ownerDeletedAt: null, updatedAt: t, rev: sql`${courses.rev} + 1` })
      .where(and(eq(courses.id, cid), isNotNull(courses.ownerDeletedAt))),
    auditInsert(db, { actorId, courseId: cid, action: 'admin.course_teacher_assign', targetType: 'user', targetId: user.id, ...meta }),
  ]);
  await bumpVersions(env, [userCoursesNs(user.id), courseNs(cid)]);
  await bumpMemberCourseLists(env, cid);
  // A promoted TA's open sockets still carry the TA role.
  if (existing?.course_role === 'ta') await kickMember(env, cid, user.id, 4001);
  await notifyRosterChanged(env, cid);
  return getAdminCourse(env, cid, null);
}
