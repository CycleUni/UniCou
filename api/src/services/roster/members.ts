/** Student membership writes shared by join-by-code, manual add and roster import. */
import { and, eq, isNull, sql } from 'drizzle-orm';
import { courseMembers, courses, createDb, rosterFreezes, users, type Database } from '../../db';
import type { Env } from '../../env';
import { now } from '../../lib/time';
import { frozenFlag } from './counted';
import { studentNoKeySql } from './studentNo';

export type JoinedVia = 'import' | 'manual' | 'join_code';

/**
 * Insert an active student, or re-activate a removed one (history kept, new seat at the end), for db.batch.
 * No-op when the user is already an active member or is staff of the course.
 * Seat = max(seat)+1 computed inside the statement. Put `lockCourse` first and `capacityGuard` second in the same batch: the lock
 * makes the MAX exact (no two joins share a seat) and the guard makes the roster limit atomic with this insert.
 * Anyone coming in while the roster is frozen is an auditing student (SDD §22.43); `auditing` forces it either way.
 * `taken`: the number they asked for and do not get, as somebody holds it (`studentNo` is null then).
 */
export function upsertStudent(
  db: Database,
  courseId: string,
  userId: string,
  studentNo: string | null,
  via: JoinedVia,
  { auditing = false, taken = null }: { auditing?: boolean; taken?: string | null } = {},
) {
  const sameConfirmed = sql`excluded.student_no_state = 'claimed' AND ${courseMembers.studentNoState} = 'confirmed'
                              AND ${studentNoKeySql(sql`excluded.student_no`)} = ${studentNoKeySql(courseMembers.studentNo)}`;
  return db
    .insert(courseMembers)
    .values({
      courseId,
      userId,
      courseRole: 'student',
      seatNo: sql`(SELECT COALESCE(MAX(${courseMembers.seatNo}), 0) + 1 FROM ${courseMembers} WHERE ${courseMembers.courseId} = ${courseId})`,
      studentNo,
      // A number the student typed when joining is a claim until the roster matches it or staff confirm it (SDD §22.69);
      // a number staff enter (manual add, import) is the roster itself.
      studentNoState: studentNo === null ? null : via === 'join_code' ? 'claimed' : 'confirmed',
      studentNoFromRoster: studentNo === null ? null : via !== 'join_code',
      studentNoTaken: taken,
      joinedVia: via,
      status: 'active',
      createdAt: now(),
      auditing: auditing ? true : frozenFlag(courseId),
    })
    .onConflictDoUpdate({
      target: [courseMembers.courseId, courseMembers.userId],
      set: {
        status: 'active',
        removedAt: null,
        seatNo: sql`excluded.seat_no`,
        joinedVia: sql`excluded.joined_via`,
        auditing: sql`excluded.auditing`,
        // A returning student takes the number given now (or none); the one left on the removed row is not revived, so a
        // number given to someone else meanwhile cannot block the rejoin. Re-joining with the same confirmed number keeps it
        // confirmed, as it was spelled (SDD §22.69).
        studentNo: sql`CASE WHEN ${sameConfirmed} THEN ${courseMembers.studentNo} ELSE excluded.student_no END`,
        studentNoState: sql`CASE WHEN ${sameConfirmed} THEN 'confirmed' ELSE excluded.student_no_state END`,
        studentNoFromRoster: sql`CASE WHEN ${sameConfirmed} THEN 1 ELSE excluded.student_no_from_roster END`,
        studentNoTaken: sql`excluded.student_no_taken`,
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

export const activeStudentCountStmt = (db: Database, courseId: string) =>
  db
    .select({ n: sql<number>`COUNT(*)` })
    .from(courseMembers)
    .where(and(eq(courseMembers.courseId, courseId), eq(courseMembers.courseRole, 'student'), eq(courseMembers.status, 'active')));

export async function activeStudentCount(env: Env, courseId: string): Promise<number> {
  const [row] = await activeStudentCountStmt(createDb(env.UNICOU_DB), courseId);
  return row?.n ?? 0;
}

/** A row when an active member of the course already holds [studentNo] in any state (claimed, confirmed, conflict). */
export const studentNoHeldStmt = (db: Database, courseId: string, studentNo: string | null) =>
  db
    .select({ one: sql<number>`1` })
    .from(courseMembers)
    .where(
      and(
        eq(courseMembers.courseId, courseId),
        sql`${studentNoKeySql(courseMembers.studentNo)} = ${studentNoKeySql(studentNo)}`,
        eq(courseMembers.status, 'active'),
      ),
    )
    .limit(1);

/** A row while the course's roster is frozen (SDD §22.43). */
export const openFreezeStmt = (db: Database, courseId: string) =>
  db
    .select({ id: rosterFreezes.id })
    .from(rosterFreezes)
    .where(and(eq(rosterFreezes.courseId, courseId), isNull(rosterFreezes.unfrozenAt)))
    .limit(1);

/** The account of an e-mail address with its place in the course (`status` null: never a member), in one read. */
export const accountInCourse = (db: Database, courseId: string, email: string) =>
  db
    .select({
      id: users.id,
      email: users.email,
      display_name: users.displayName,
      role: users.role,
      is_banned: users.isBanned,
      activated_at: users.activatedAt,
      course_role: courseMembers.courseRole,
      status: courseMembers.status,
      member_since: courseMembers.createdAt,
    })
    .from(users)
    .leftJoin(courseMembers, and(eq(courseMembers.userId, users.id), eq(courseMembers.courseId, courseId)))
    .where(and(eq(users.email, email), isNull(users.deletedAt)))
    .limit(1);

export const membershipStmt = (db: Database, courseId: string, userId: string) =>
  db
    .select({
      course_role: courseMembers.courseRole,
      status: courseMembers.status,
      auditing: courseMembers.auditing,
      student_no_state: courseMembers.studentNoState,
    })
    .from(courseMembers)
    .where(and(eq(courseMembers.courseId, courseId), eq(courseMembers.userId, userId)))
    .limit(1);

export async function membershipOf(
  env: Env,
  courseId: string,
  userId: string,
): Promise<{ course_role: string; status: string; auditing: boolean } | null> {
  const [row] = await membershipStmt(createDb(env.UNICOU_DB), courseId, userId);
  return row ?? null;
}

/**
 * True for a Postgres unique violation (23505), optionally on `needle`: `table.` (the table), a column (named in the error's
 * detail, `Key (course_id, student_no)=…`), or a constraint / index name. Drizzle wraps single-query errors in DrizzleQueryError
 * (the driver's error lives in `cause`), so the cause chain is checked too.
 */
export function isUniqueViolation(e: unknown, needle?: string): boolean {
  for (let cur: unknown = e, depth = 0; cur !== undefined && cur !== null && depth < 5; depth++) {
    const pg = cur as { code?: unknown; constraint_name?: unknown; table_name?: unknown; detail?: unknown };
    if (pg.code === '23505') {
      if (needle === undefined) return true;
      const table = typeof pg.table_name === 'string' ? pg.table_name : '';
      const rest = [pg.constraint_name, pg.detail].filter((x): x is string => typeof x === 'string').join(' ');
      const [t, c] = needle.includes('.') ? needle.split('.') : [undefined, needle];
      if ((t === undefined || t === table) && (c === '' || rest.includes(c) || table === c)) return true;
    }
    cur = cur instanceof Error ? cur.cause : undefined;
  }
  return false;
}
