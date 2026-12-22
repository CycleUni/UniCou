/**
 * Course-wide write ordering and limits for the roster (members, seats, groups), as statements for `runBatch`.
 *
 * A batch is one transaction (BEGIN … COMMIT), so `lockCourse` as its FIRST statement takes a per-course advisory transaction lock:
 * two batches of the same course run one after the other, and each statement after the lock sees what the previous batch committed
 * (READ COMMITTED takes a fresh snapshot per statement). That makes `MAX(seat_no) + 1` and the "count < limit" guards below exact.
 * Different courses never wait for each other. The unique index `ux_cm_course_seat` stays as the backstop.
 */
import { and, count, eq, inArray, sql } from 'drizzle-orm';
import { courseMembers, raw, runBatch, type Database, type Statement } from '../../db';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';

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
export function capacityGuard(courseId: string, what: Capped, extra: number): Statement {
  const have =
    what === 'roster'
      ? sql`(SELECT COUNT(*) FROM course_members WHERE course_id = ${courseId} AND course_role = 'student' AND status = 'active')`
      : sql`(SELECT COUNT(*) FROM groups WHERE course_id = ${courseId} AND deleted_at IS NULL)`;
  const limit = what === 'roster' ? POLICY.ROSTER_MAX : POLICY.GROUPS_MAX;
  return raw(
    sql`SELECT CAST((SELECT ${MARK + what}::text WHERE ${have} + ${sql.raw(String(Math.trunc(extra)))} > ${sql.raw(String(limit))}) AS integer)`,
  );
}

/**
 * Fails the whole batch when making [userId] active staff (teacher or TA) would exceed COURSE_STAFF_MAX (SDD §22.73). Someone who
 * already is active staff passes, whatever the count, so a change of role never fails, not even in a course above the limit.
 * `ifTaught`: only while the course has an active teacher (a platform admin naming one for a course without any).
 * Pending invitations are active members, so they count. Must come after `lockCourse`; run the batch through `staffBatch`.
 */
export function staffGuard(courseId: string, userId: string, opts: { ifTaught?: boolean } = {}): Statement {
  const staff = sql`FROM course_members WHERE course_id = ${courseId} AND course_role IN ('owner', 'ta') AND status = 'active'`;
  return raw(
    sql`SELECT CAST((SELECT ${`${MARK}staff`}::text WHERE NOT EXISTS (SELECT 1 ${staff} AND user_id = ${userId})
          ${opts.ifTaught === true ? sql`AND EXISTS (SELECT 1 ${staff} AND course_role = 'owner')` : sql``}
          AND (SELECT COUNT(*) ${staff}) >= ${sql.raw(String(POLICY.COURSE_STAFF_MAX))}) AS integer)`,
  );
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

/** Refuses before an account is made for someone who cannot be added anyway; `staffGuard` in the batch is the exact check. */
export async function assertStaffRoom(db: Database, courseId: string): Promise<void> {
  const [row] = await db
    .select({ n: count() })
    .from(courseMembers)
    .where(
      and(eq(courseMembers.courseId, courseId), inArray(courseMembers.courseRole, ['owner', 'ta']), eq(courseMembers.status, 'active')),
    );
  if ((row?.n ?? 0) >= POLICY.COURSE_STAFF_MAX) throw staffLimit();
}

/** True when `capacityGuard` for `what` refused the batch (the driver's error, or a DrizzleQueryError wrapping it). */
export function isCapacityExceeded(e: unknown, what: Capped | 'staff'): boolean {
  for (let cur: unknown = e, depth = 0; cur instanceof Error && depth < 5; depth++, cur = cur.cause)
    if (cur.message.includes(MARK + what)) return true;
  return false;
}
