/** Course membership lookup for requireCourseRole (one indexed PK lookup + course row). */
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
}

export async function loadCourseAccess(env: Env, courseId: string, userId: string): Promise<CourseAccess | null> {
  let row: {
    course_role: CourseRole;
    stats_rev: number;
    visible_to_students: number;
    student_history_enabled: number;
    archived_at: number | null;
  } | null;
  try {
    row = await env.DB.prepare(
      `SELECT cm.course_role, c.stats_rev, c.visible_to_students, c.student_history_enabled, c.archived_at
         FROM course_members cm JOIN courses c ON c.id = cm.course_id
        WHERE cm.course_id = ? AND cm.user_id = ? AND cm.status = 'active' AND c.deleted_at IS NULL`,
    )
      .bind(courseId, userId)
      .first();
  } catch (e) {
    throw new AppError('common.errUnavailable', { cause: e });
  }
  if (row === null) return null;
  return {
    courseId,
    role: row.course_role,
    statsRev: row.stats_rev,
    visibleToStudents: row.visible_to_students === 1,
    studentHistory: row.student_history_enabled === 1,
    archived: row.archived_at !== null,
  };
}

export async function folderCourseId(env: Env, folderId: string): Promise<string | null> {
  const row = await env.DB.prepare(`SELECT course_id FROM folders WHERE id = ? AND deleted_at IS NULL`)
    .bind(folderId)
    .first<{ course_id: string }>();
  return row?.course_id ?? null;
}

export async function rosterImportCourseId(env: Env, importId: string): Promise<string | null> {
  const row = await env.DB.prepare(`SELECT course_id FROM roster_imports WHERE id = ?`).bind(importId).first<{ course_id: string }>();
  return row?.course_id ?? null;
}

export async function activityCourseId(env: Env, activityId: string): Promise<string | null> {
  const row = await env.DB.prepare(`SELECT course_id FROM activities WHERE id = ? AND deleted_at IS NULL`)
    .bind(activityId)
    .first<{ course_id: string }>();
  return row?.course_id ?? null;
}
