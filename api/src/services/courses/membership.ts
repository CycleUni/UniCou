/** Course membership lookup for requireCourseRole (one indexed PK lookup + course row). */
import { and, eq, gt, isNull, sql, type SQL } from 'drizzle-orm';
import type { PgColumn } from 'drizzle-orm/pg-core';
import {
  activities,
  announcements,
  assignments,
  attendanceSchedules,
  attendanceSessions,
  courseMembers,
  courses,
  createDb,
  discussionTopics,
  folders,
  groups,
  rosterImports,
  type Database,
} from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';

export type CourseRole = 'owner' | 'ta' | 'student';

export interface CourseAccess {
  courseId: string;
  role: CourseRole;
  statsRev: number;
  visibleToStudents: boolean;
  /** T-CRS-08: students may see closed activities / their history. */
  studentHistory: boolean;
  /** SDD §22.11: archived courses are read-only (requireActiveCourse). */
  archived: boolean;
  /** SDD §22.14: the course's primary teacher (`courses.owner_id`); other teachers are co-teachers. */
  primary: boolean;
}

/** The tables a course route's path may name instead of the course itself. */
const RESOURCES = {
  activities,
  attendance: attendanceSessions,
  announcements,
  assignments,
  discussions: discussionTopics,
  folders,
  groups,
  'attendance-schedules': attendanceSchedules,
} as const;
export type CourseResource = 'courses' | keyof typeof RESOURCES;

/** The user's membership of the course that `id` is (a value or a subquery), or belongs to (one statement either way). */
export function accessStmt(db: Database, resource: CourseResource, id: string | SQL, userId: string) {
  const table = resource === 'courses' ? null : RESOURCES[resource];
  const courseId =
    table === null
      ? id
      : db
          .select({ id: table.courseId })
          .from(table)
          .where(and(eq(table.id, id), isNull(table.deletedAt)));
  return db
    .select({
      course_id: courses.id,
      course_role: courseMembers.courseRole,
      stats_rev: courses.statsRev,
      visible_to_students: courses.visibleToStudents,
      student_history_enabled: courses.studentHistoryEnabled,
      archived_at: courses.archivedAt,
      owner_id: courses.ownerId,
    })
    .from(courseMembers)
    .innerJoin(courses, eq(courses.id, courseMembers.courseId))
    .where(
      and(
        eq(courseMembers.courseId, courseId),
        eq(courseMembers.userId, userId),
        eq(courseMembers.status, 'active'),
        isNull(courses.deletedAt),
      ),
    )
    .limit(1);
}

/**
 * In SQL: the user teaches or assists in the course. For a staff-only part of a read that is sent before the role is known (with
 * the sign-in check): for a student Postgres skips that part. The route still checks the role before anything is answered.
 */
export const isStaffOf = (courseId: string, userId: string): SQL =>
  sql`EXISTS (SELECT 1 FROM course_members sm WHERE sm.course_id = ${courseId} AND sm.user_id = ${userId}
        AND sm.status = 'active' AND sm.course_role IN ('owner', 'ta'))`;

type AccessRow = Awaited<ReturnType<typeof accessStmt>>[number];

function toAccess(row: AccessRow | undefined, userId: string): CourseAccess | null {
  if (!row) return null;
  return {
    courseId: row.course_id,
    role: row.course_role,
    statsRev: row.stats_rev,
    visibleToStudents: row.visible_to_students,
    studentHistory: row.student_history_enabled,
    archived: row.archived_at !== null,
    primary: row.owner_id === userId,
  };
}

/** Deleted, and recently enough to be put back. */
export const restorable = (deletedAt: PgColumn): SQL => gt(deletedAt, now() - POLICY.DELETED_RESTORE_WINDOW);

/** The course of something deleted that can still be put back (the lookups above no longer find it); null for anything else. */
export async function courseOfDeleted(env: Env, resource: 'activities' | 'assignments' | 'folders', id: string): Promise<string | null> {
  const table = RESOURCES[resource];
  const [row] = await createDb(env.UNICOU_DB)
    .select({ course_id: table.courseId })
    .from(table)
    .where(and(eq(table.id, id), restorable(table.deletedAt)))
    .limit(1);
  return row?.course_id ?? null;
}

/** A student of a course hidden from students (T-CRS-06) gets null, as if not a member. */
export function visibleAccess(row: AccessRow | undefined, userId: string): CourseAccess | null {
  const access = toAccess(row, userId);
  return access?.role === 'student' && !access.visibleToStudents ? null : access;
}

async function readAccess(env: Env, resource: CourseResource, id: string, userId: string): Promise<AccessRow | undefined> {
  try {
    return (await accessStmt(createDb(env.UNICOU_DB), resource, id, userId))[0];
  } catch (e) {
    throw new AppError('common.errUnavailable', { cause: e });
  }
}

export async function loadCourseAccess(env: Env, courseId: string, userId: string): Promise<CourseAccess | null> {
  return toAccess(await readAccess(env, 'courses', courseId, userId), userId);
}

/**
 * loadCourseAccess, except a student of a course hidden from students (T-CRS-06) gets null, as if not a member.
 * Use this wherever a course is reached without requireCourseRole (file URLs, live tickets), so hiding a course
 * also hides its files and questions.
 */
export async function loadVisibleCourseAccess(
  env: Env,
  id: string,
  userId: string,
  resource: CourseResource = 'courses',
): Promise<CourseAccess | null> {
  return visibleAccess(await readAccess(env, resource, id, userId), userId);
}

export async function rosterImportCourseId(env: Env, importId: string): Promise<string | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ course_id: rosterImports.courseId })
    .from(rosterImports)
    .where(eq(rosterImports.id, importId))
    .limit(1);
  return row?.course_id ?? null;
}

export async function activityCourseId(env: Env, activityId: string): Promise<string | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ course_id: activities.courseId })
    .from(activities)
    .where(and(eq(activities.id, activityId), isNull(activities.deletedAt)))
    .limit(1);
  return row?.course_id ?? null;
}
