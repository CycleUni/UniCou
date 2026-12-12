/** Student membership writes shared by join-by-code, manual add and roster import. */
import { and, eq, sql } from 'drizzle-orm';
import { courseMembers, courses, createDb, type Database } from '../../db';
import type { Env } from '../../env';
import { now } from '../../lib/time';

export type JoinedVia = 'import' | 'manual' | 'join_code';

/**
 * Insert an active student, or re-activate a removed one (history kept, new seat at the end), for db.batch.
 * No-op when the user is already an active member or is staff of the course.
 * Seat = max(seat)+1 computed inside the statement (D1 serialises writes, so it cannot collide).
 */
export function upsertStudent(db: Database, courseId: string, userId: string, studentNo: string | null, via: JoinedVia) {
  return db
    .insert(courseMembers)
    .values({
      courseId,
      userId,
      courseRole: 'student',
      seatNo: sql`(SELECT COALESCE(MAX(${courseMembers.seatNo}), 0) + 1 FROM ${courseMembers} WHERE ${courseMembers.courseId} = ${courseId})`,
      studentNo,
      // A number typed by the student at joining is a claim until the roster matches it or staff confirm it (Q15);
      // staff-entered numbers (manual add, import) are the roster itself.
      studentNoState: studentNo === null ? null : via === 'join_code' ? 'claimed' : 'confirmed',
      joinedVia: via,
      status: 'active',
      createdAt: now(),
    })
    .onConflictDoUpdate({
      target: [courseMembers.courseId, courseMembers.userId],
      set: {
        status: 'active',
        removedAt: null,
        seatNo: sql`excluded.seat_no`,
        joinedVia: sql`excluded.joined_via`,
        studentNo: sql`COALESCE(excluded.student_no, ${courseMembers.studentNo})`,
        // Re-joining with the number already on the row keeps its state (a confirmed number does not fall back to a claim).
        studentNoState: sql`CASE WHEN excluded.student_no IS NULL OR (excluded.student_no_state = 'claimed' AND excluded.student_no IS ${courseMembers.studentNo})
                                 THEN ${courseMembers.studentNoState} ELSE excluded.student_no_state END`,
      },
      setWhere: sql`${courseMembers.status} = 'removed' AND ${courseMembers.courseRole} = 'student'`,
    });
}

/** Bump courses.stats_rev (stats cache key), for db.batch. */
export function bumpStatsRev(db: Database, courseId: string) {
  return db
    .update(courses)
    .set({ statsRev: sql`${courses.statsRev} + 1` })
    .where(eq(courses.id, courseId));
}

export async function activeStudentCount(env: Env, courseId: string): Promise<number> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ n: sql<number>`COUNT(*)` })
    .from(courseMembers)
    .where(and(eq(courseMembers.courseId, courseId), eq(courseMembers.courseRole, 'student'), eq(courseMembers.status, 'active')));
  return row?.n ?? 0;
}

/** True when an active member of the course already holds [studentNo] in any state (claimed, confirmed, conflict). */
export async function studentNoHeld(env: Env, courseId: string, studentNo: string): Promise<boolean> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ one: sql<number>`1` })
    .from(courseMembers)
    .where(and(eq(courseMembers.courseId, courseId), eq(courseMembers.studentNo, studentNo), eq(courseMembers.status, 'active')))
    .limit(1);
  return row !== undefined;
}

export async function membershipOf(env: Env, courseId: string, userId: string): Promise<{ course_role: string; status: string } | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ course_role: courseMembers.courseRole, status: courseMembers.status })
    .from(courseMembers)
    .where(and(eq(courseMembers.courseId, courseId), eq(courseMembers.userId, userId)))
    .limit(1);
  return row ?? null;
}

/**
 * True for a SQLite UNIQUE failure (optionally on `needle`, e.g. 'groups.' or 'student_no'). Drizzle wraps
 * single-query errors in DrizzleQueryError (the D1 message lives in `cause`), so the cause chain is checked too.
 */
export function isUniqueViolation(e: unknown, needle?: string): boolean {
  for (let cur: unknown = e, depth = 0; cur !== undefined && cur !== null && depth < 5; depth++) {
    const s = cur instanceof Error ? `${cur.name}: ${cur.message}` : typeof cur === 'string' ? cur : '';
    if (s.includes('UNIQUE constraint failed') && (needle === undefined || s.includes(needle))) return true;
    cur = cur instanceof Error ? cur.cause : undefined;
  }
  return false;
}
