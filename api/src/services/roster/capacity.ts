/**
 * Course-wide write ordering and limits for the roster (members, seats, groups), as statements for `runBatch`.
 *
 * A batch is one transaction (BEGIN … COMMIT), so `lockCourse` as its FIRST statement takes a per-course advisory transaction lock:
 * two batches of the same course run one after the other, and each statement after the lock sees what the previous batch committed
 * (READ COMMITTED takes a fresh snapshot per statement). That makes `MAX(seat_no) + 1` and the "count < limit" guards below exact.
 * Different courses never wait for each other. The unique index `ux_cm_course_seat` stays as the backstop.
 */
import { and, count, eq, inArray, sql, type SQL } from 'drizzle-orm';
import { courseMembers, raw, runBatch, type Database, type Statement } from '../../db';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { studentNoKeySql } from './studentNo';

export type Capped = 'roster' | 'groups';

/** First statement of any batch that writes seats, members or groups of the course. */
export function lockCourse(courseId: string): Statement {
  return raw(sql`SELECT pg_advisory_xact_lock(hashtextextended(${`roster:${courseId}`}::text, 0))`);
}

const MARK = 'capacity-exceeded:';

/**
 * Fails the whole batch (rolls it back) when the course already holds more than `limit - extra` active students / groups, i.e. when
 * adding `extra` more would exceed it. Must come after `lockCourse`. Catch it with `isCapacityExceeded`.
 * The failure is a cast of a marker string, which only the taken branch ever evaluates (a subquery, so it is not constant-folded).
 */
export const capacityGuard = (courseId: string, what: Capped, extra: number): Statement =>
  raw(sql`SELECT ${capacityCheck(courseId, what, extra)}`);

/** `capacityGuard` as an expression, for the `checks` of a `oneWrite` whose first statement is `lockCourse`. */
export function capacityCheck(courseId: string, what: Capped, extra: number): SQL {
  const have =
    what === 'roster'
      ? sql`(SELECT COUNT(*) FROM course_members WHERE course_id = ${courseId} AND course_role = 'student' AND status = 'active')`
      : sql`(SELECT COUNT(*) FROM groups WHERE course_id = ${courseId} AND deleted_at IS NULL)`;
  const limit = what === 'roster' ? POLICY.ROSTER_MAX : POLICY.GROUPS_MAX;
  return sql`CAST((SELECT ${MARK + what}::text WHERE ${have} + ${sql.raw(String(Math.trunc(extra)))} > ${sql.raw(String(limit))}) AS integer)`;
}

/**
 * Fails the whole batch when another active member holds the number `no`, in any state: the unique index skips numbers in conflict.
 * Must come after `lockCourse`; its refusal is `isCapacityExceeded(e, 'student_no')`.
 */
export const studentNoFreeCheck = (courseId: string, userId: string, no: SQL): SQL =>
  sql`CAST((SELECT ${`${MARK}student_no`}::text WHERE EXISTS (SELECT 1 FROM course_members
        WHERE course_id = ${courseId} AND status = 'active' AND user_id <> ${userId}
          AND ${studentNoKeySql(sql`student_no`)} = ${studentNoKeySql(no)})) AS integer)`;

/** Fails the whole batch when the first write of the `oneWrite` hit nothing: `isCapacityExceeded(e, 'no_row')`. */
export const hitCheck = (): SQL => sql`CAST((SELECT ${`${MARK}no_row`}::text WHERE NOT EXISTS (SELECT 1 FROM w0)) AS integer)`;

/**
 * Fails the whole batch when making [userId] active staff (teacher or TA) would exceed COURSE_STAFF_MAX (SDD §22.73). Someone who
 * already is active staff passes, whatever the count, so a change of role never fails, not even in a course above the limit.
 * `ifTaught`: only while the course has an active teacher (a platform admin naming one for a course without any).
 * Pending invitations are active members, so they count. Must come after `lockCourse`; run the batch through `staffBatch`.
 */
export const staffGuard = (courseId: string, userId: string, opts: { ifTaught?: boolean } = {}): Statement =>
  raw(sql`SELECT ${staffCheck(courseId, userId, opts)}`);

/** `staffGuard` as an expression (see `capacityCheck`); its refusal is `isCapacityExceeded(e, 'staff')`. */
export function staffCheck(courseId: string, userId: string, opts: { ifTaught?: boolean } = {}): SQL {
  const staff = sql`FROM course_members WHERE course_id = ${courseId} AND course_role IN ('owner', 'ta') AND status = 'active'`;
  return sql`CAST((SELECT ${`${MARK}staff`}::text WHERE NOT EXISTS (SELECT 1 ${staff} AND user_id = ${userId})
          ${opts.ifTaught === true ? sql`AND EXISTS (SELECT 1 ${staff} AND course_role = 'owner')` : sql``}
          AND (SELECT COUNT(*) ${staff}) >= ${sql.raw(String(POLICY.COURSE_STAFF_MAX))}) AS integer)`;
}

export const staffLimit = () => new AppError('courses.errStaffLimit', { extra: { max: POLICY.COURSE_STAFF_MAX } });

/** `runBatch` for a batch with a `staffGuard`: its refusal becomes 409 courses.errStaffLimit. */
export async function staffBatch(db: Database, statements: readonly Statement[]): Promise<void> {
  try {
    await runBatch(db, statements);
  } catch (e) {
    if (isCapacityExceeded(e, 'staff')) throw staffLimit();
    throw e;
  }
}

/** Active staff of the course, to refuse before an account is made for someone who cannot be added anyway; `staffCheck` is exact. */
export const staffCountStmt = (db: Database, courseId: string) =>
  db
    .select({ n: count() })
    .from(courseMembers)
    .where(
      and(eq(courseMembers.courseId, courseId), inArray(courseMembers.courseRole, ['owner', 'ta']), eq(courseMembers.status, 'active')),
    );

/** True when `capacityGuard` for `what` refused the batch (the driver's error, or a DrizzleQueryError wrapping it). */
export function isCapacityExceeded(e: unknown, what: Capped | 'staff' | 'student_no' | 'no_row'): boolean {
  for (let cur: unknown = e, depth = 0; cur instanceof Error && depth < 5; depth++, cur = cur.cause)
    if (cur.message.includes(MARK + what)) return true;
  return false;
}
