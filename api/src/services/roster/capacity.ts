/**
 * Course-wide write ordering and limits for the roster (members, seats, groups), as statements for `runBatch`.
 *
 * A batch is one transaction (BEGIN … COMMIT), so `lockCourse` as its FIRST statement takes a per-course advisory transaction lock:
 * two batches of the same course run one after the other, and each statement after the lock sees what the previous batch committed
 * (READ COMMITTED takes a fresh snapshot per statement). That makes `MAX(seat_no) + 1` and the "count < limit" guards below exact.
 * Different courses never wait for each other. The unique index `ux_cm_course_seat` stays as the backstop.
 */
import { sql } from 'drizzle-orm';
import { raw, type Statement } from '../../db';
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
  const count =
    what === 'roster'
      ? sql`(SELECT COUNT(*) FROM course_members WHERE course_id = ${courseId} AND course_role = 'student' AND status = 'active')`
      : sql`(SELECT COUNT(*) FROM groups WHERE course_id = ${courseId} AND deleted_at IS NULL)`;
  const limit = what === 'roster' ? POLICY.ROSTER_MAX : POLICY.GROUPS_MAX;
  return raw(
    sql`SELECT CAST((SELECT ${MARK + what}::text WHERE ${count} + ${sql.raw(String(Math.trunc(extra)))} > ${sql.raw(String(limit))}) AS integer)`,
  );
}

/** True when `capacityGuard` for `what` refused the batch (the driver's error, or a DrizzleQueryError wrapping it). */
export function isCapacityExceeded(e: unknown, what: Capped): boolean {
  for (let cur: unknown = e, depth = 0; cur instanceof Error && depth < 5; depth++, cur = cur.cause)
    if (cur.message.includes(MARK + what)) return true;
  return false;
}
