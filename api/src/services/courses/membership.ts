/** Course membership lookup for requireCourseRole (one indexed PK lookup + course row). */
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';

export type CourseRole = 'owner' | 'ta' | 'student';

export interface CourseAccess {
  courseId: string;
  role: CourseRole;
  statsRev: number;
  visibleToStudents: boolean;
}

export async function loadCourseAccess(env: Env, courseId: string, userId: string): Promise<CourseAccess | null> {
  let row: { course_role: CourseRole; stats_rev: number; visible_to_students: number } | null;
  try {
    row = await env.DB.prepare(
      `SELECT cm.course_role, c.stats_rev, c.visible_to_students
         FROM course_members cm JOIN courses c ON c.id = cm.course_id
        WHERE cm.course_id = ? AND cm.user_id = ? AND cm.status = 'active' AND c.deleted_at IS NULL`,
    )
      .bind(courseId, userId)
      .first();
  } catch (e) {
    throw new AppError('common.errUnavailable', { cause: e });
  }
  if (row === null) return null;
  return { courseId, role: row.course_role, statsRev: row.stats_rev, visibleToStudents: row.visible_to_students === 1 };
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
