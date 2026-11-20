/** Student membership writes shared by join-by-code, manual add and roster import. */
import type { Env } from '../../env';
import { now } from '../../lib/time';

export type JoinedVia = 'import' | 'manual' | 'join_code';

/**
 * Insert an active student, or re-activate a removed one (history kept, new seat at the end).
 * No-op when the user is already an active member or is staff of the course.
 * Seat = max(seat)+1 computed inside the statement (D1 serialises writes, so it cannot collide).
 */
export function upsertStudentStmt(
  env: Env,
  courseId: string,
  userId: string,
  studentNo: string | null,
  via: JoinedVia,
): D1PreparedStatement {
  const t = now();
  return env.DB.prepare(
    `INSERT INTO course_members (course_id, user_id, course_role, seat_no, student_no, joined_via, status, created_at)
     VALUES (?1, ?2, 'student', (SELECT COALESCE(MAX(seat_no), 0) + 1 FROM course_members WHERE course_id = ?1), ?3, ?4, 'active', ?5)
     ON CONFLICT (course_id, user_id) DO UPDATE SET
       status = 'active', removed_at = NULL, seat_no = excluded.seat_no, joined_via = excluded.joined_via,
       student_no = COALESCE(excluded.student_no, course_members.student_no)
     WHERE course_members.status = 'removed' AND course_members.course_role = 'student'`,
  ).bind(courseId, userId, studentNo, via, t);
}

export function bumpStatsRevStmt(env: Env, courseId: string): D1PreparedStatement {
  return env.DB.prepare(`UPDATE courses SET stats_rev = stats_rev + 1 WHERE id = ?`).bind(courseId);
}

export async function activeStudentCount(env: Env, courseId: string): Promise<number> {
  const row = await env.DB.prepare(
    `SELECT COUNT(*) AS n FROM course_members WHERE course_id = ? AND course_role = 'student' AND status = 'active'`,
  )
    .bind(courseId)
    .first<{ n: number }>();
  return row?.n ?? 0;
}

export async function membershipOf(env: Env, courseId: string, userId: string): Promise<{ course_role: string; status: string } | null> {
  return env.DB.prepare(`SELECT course_role, status FROM course_members WHERE course_id = ? AND user_id = ?`)
    .bind(courseId, userId)
    .first();
}

export function isUniqueViolation(e: unknown, needle?: string): boolean {
  const s = String(e);
  return s.includes('UNIQUE constraint failed') && (needle === undefined || s.includes(needle));
}
