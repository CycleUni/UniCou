/**
 * Upper bounds on what people can create (SDD §22.73). A cap costs no extra statement: `capped()` is the value of the new row's
 * timestamp column, and evaluating it fails the INSERT (so the whole `runBatch`, all or nothing) when the row would exceed the cap.
 * middleware/error.ts turns that failure into 409 common.errLimitReached `{ what, max }`; no call site needs a catch.
 *  - Rows not deleted are counted (that is what the indexes cover, and deleting something makes room).
 *  - There is no lock: creates racing each other may overshoot by the few requests in flight. Seats, groups and staff, where the
 *    number must be exact, use services/roster/capacity.ts instead.
 */
import { sql, type SQL } from 'drizzle-orm';
import { AppError } from './errors';
import { POLICY, type PolicyKey } from './policy';

/** What is counted (`id` = the course unless said otherwise) and the POLICY key of its cap, read at call time. */
const CAPS = {
  activities: ['COURSE_ACTIVITIES_MAX', (id) => sql`activities WHERE course_id = ${id} AND deleted_at IS NULL`],
  assignments: ['COURSE_ASSIGNMENTS_MAX', (id) => sql`assignments WHERE course_id = ${id} AND deleted_at IS NULL`],
  announcements: ['COURSE_ANNOUNCEMENTS_MAX', (id) => sql`announcements WHERE course_id = ${id} AND deleted_at IS NULL`],
  topics: ['COURSE_TOPICS_MAX', (id) => sql`discussion_topics WHERE course_id = ${id} AND deleted_at IS NULL`],
  /** Per topic. */
  replies: ['TOPIC_REPLIES_MAX', (id) => sql`discussion_replies WHERE topic_id = ${id} AND deleted_at IS NULL`],
  /** Per course and student. */
  messages: ['THREAD_MESSAGES_MAX', (id, uid) => sql`course_messages WHERE course_id = ${id} AND student_id = ${uid}`],
  /** Dated folders are made by playing an activity, one a day at most: never counted, never refused. */
  folders: ['COURSE_FOLDERS_MAX', (id) => sql`folders WHERE course_id = ${id} AND deleted_at IS NULL AND auto_date IS NULL`],
  attendance_sessions: ['COURSE_ATTENDANCE_MAX', (id) => sql`attendance_sessions WHERE course_id = ${id} AND deleted_at IS NULL`],
  attendance_schedules: ['COURSE_SCHEDULES_MAX', (id) => sql`attendance_schedules WHERE course_id = ${id} AND deleted_at IS NULL`],
  /** Per student: courses joined as a student that are not archived. */
  joined_courses: [
    'JOINED_COURSES_MAX',
    (id) => sql`course_members m JOIN courses c ON c.id = m.course_id WHERE m.user_id = ${id} AND m.status = 'active'
      AND m.course_role = 'student' AND c.archived_at IS NULL AND c.deleted_at IS NULL`,
  ],
  /** Per user; the person being blocked again is not counted, so repeating a block stays harmless. */
  blocks: ['BLOCKS_MAX', (id, uid) => sql`user_blocks WHERE blocker_id = ${id} AND blocked_id <> ${uid}`],
  /** Per reporter, not handled yet. */
  reports: [
    'OPEN_REPORTS_MAX',
    (id, target) => sql`content_reports WHERE reporter_id = ${id} AND status = 'open' AND target_id <> ${target}`,
  ],
  /** Per activity. */
  score_corrections: ['SCORE_CORRECTIONS_MAX', (id) => sql`score_corrections WHERE activity_id = ${id}`],
  /** Lifted ones (the one in force is unique). */
  roster_freezes: ['ROSTER_FREEZES_MAX', (id) => sql`roster_freezes WHERE course_id = ${id} AND unfrozen_at IS NOT NULL`],
} satisfies Record<string, readonly [PolicyKey, (id: string, sub: string) => SQL]>;

export type CapName = keyof typeof CAPS;
/** Caps checked in code, on a number already read: the runs of one activity, one user's files in one course or personal sets. */
type CheckedCap = 'activity_runs' | 'course_files' | 'set_media_files' | 'teacher_invites';

const maxOf = (what: CapName): number => POLICY[CAPS[what][0]];

/** `(SELECT COUNT(*) …)`, to add to a read that is sent anyway. */
export const capCount = (what: CapName, id: string, sub = ''): SQL<number> => sql<number>`(SELECT COUNT(*) FROM ${CAPS[what][1](id, sub)})`;

export const limitReached = (what: CapName | CheckedCap, max: number) => new AppError('common.errLimitReached', { extra: { what, max } });

/** Throws when `have` + `extra` exceeds the cap, for a count already in hand (before something costly, such as copying files). */
export function assertCap(what: CapName, have: number, extra: number): void {
  if (have + extra > maxOf(what)) throw limitReached(what, maxOf(what));
}

const MARK = 'limit-reached:';

/**
 * `t` (epoch ms) as the timestamp of a new row; the statement fails when the rows counted plus `extra` new ones exceed the cap.
 * The failure is a cast of a marker, in a subquery so only the taken branch evaluates it (as `capacityGuard`).
 */
export function capped(what: CapName, t: number, id: string, opts: { sub?: string; extra?: number } = {}): SQL<number> {
  const max = maxOf(what);
  const over = sql`${capCount(what, id, opts.sub)} + ${sql.raw(String(Math.trunc(opts.extra ?? 1)))} > ${sql.raw(String(max))}`;
  return sql<number>`COALESCE(CAST((SELECT ${`${MARK}${what}:${max}`}::text WHERE ${over}) AS bigint), ${t}::bigint)`;
}

/** The 409 for a failure raised by `capped` (the driver's error, or a DrizzleQueryError wrapping it); null for any other error. */
export function limitErrorOf(e: unknown): AppError | null {
  for (let cur: unknown = e, depth = 0; cur instanceof Error && depth < 5; depth++, cur = cur.cause) {
    // Only Postgres' own refusal of the cast: a wrapper's message also lists the parameters of a query that failed otherwise.
    if ((cur as { code?: unknown }).code !== '22P02') continue;
    const m = /limit-reached:([a-z_]+):(\d+)/.exec(cur.message);
    if (m) return limitReached(m[1] as CapName, Number(m[2]));
  }
  return null;
}
