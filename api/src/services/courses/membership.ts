/** Course membership lookup for requireCourseRole (one indexed PK lookup + course row). */
import { and, eq, isNull } from 'drizzle-orm';
import { activities, courseMembers, courses, createDb, folders, rosterImports } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';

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

export async function loadCourseAccess(env: Env, courseId: string, userId: string): Promise<CourseAccess | null> {
  let row:
    | {
        course_role: CourseRole;
        stats_rev: number;
        visible_to_students: boolean;
        student_history_enabled: boolean;
        archived_at: number | null;
        owner_id: string;
      }
    | undefined;
  try {
    [row] = await createDb(env.UNICOU_DB)
      .select({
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
  } catch (e) {
    throw new AppError('common.errUnavailable', { cause: e });
  }
  if (!row) return null;
  return {
    courseId,
    role: row.course_role,
    statsRev: row.stats_rev,
    visibleToStudents: row.visible_to_students,
    studentHistory: row.student_history_enabled,
    archived: row.archived_at !== null,
    primary: row.owner_id === userId,
  };
}

/**
 * loadCourseAccess, except a student of a course hidden from students (T-CRS-06) gets null, as if not a member.
 * Use this wherever a course is reached without requireCourseRole (file URLs, live tickets), so hiding a course
 * also hides its files and questions.
 */
export async function loadVisibleCourseAccess(env: Env, courseId: string, userId: string): Promise<CourseAccess | null> {
  const access = await loadCourseAccess(env, courseId, userId);
  if (access?.role === 'student' && !access.visibleToStudents) return null;
  return access;
}

export async function folderCourseId(env: Env, folderId: string): Promise<string | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ course_id: folders.courseId })
    .from(folders)
    .where(and(eq(folders.id, folderId), isNull(folders.deletedAt)))
    .limit(1);
  return row?.course_id ?? null;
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
