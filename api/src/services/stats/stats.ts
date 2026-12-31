/**
 * Grade statistics (T-GRD-01～04; D-16; feature list GRD rules), computed live from D1 — only `closed`,
 * non-deleted activities and attendance sheets count (SDD §10.6).
 *   answer rate = answered / items
 *   correct rate = correct / (answered − answered-on-keyless-items)   (NULL when the denominator is 0)
 *   attendance rate = (on_time + late) / closed sheets                   (MVP: roll call only, no T-ATT-10)
 * Per-student numbers exclude anonymous activities: attributing them to a student would de-anonymise
 * the answers (D-05). Folder-level aggregates include them.
 */
import { and, eq, gt, isNull, ne, notExists, or, sql, type SQL } from 'drizzle-orm';
import {
  activities,
  activityGroupSnapshots,
  activityItems,
  attendanceRecords,
  attendanceSessions,
  courseMembers,
  createDb,
  folders,
  guests,
  responses,
  users,
  type Database,
  runBatch,
} from '../../db';
import { read, readTogether, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import { type Cursor, decodeCursor, type Page, toPage } from '../../lib/cursor';
import { POLICY } from '../../lib/policy';
import { itemShare, shareCount } from './applicable';
import { countedAnswer, inClosedActivities, inClosedSheets, keyShown } from './scope';
import { countedStudents } from '../roster/counted';

const ratio = (num: number, den: number): number | null => (den > 0 ? Math.round((num / den) * 10_000) / 10_000 : null);

export interface StudentStats {
  user_id: string;
  display_name: string;
  student_no: string | null;
  seat_no: number | null;
  total_items: number;
  answered: number;
  correct: number;
  answer_rate: number | null;
  correct_rate: number | null;
}

/** Public-play guests answer the activity but are not course members: left out of course statistics. */
const notGuest = (db: Database) =>
  notExists(
    db
      .select({ one: sql`1` })
      .from(guests)
      .where(eq(guests.id, responses.userId)),
  );

/** An answer of the activity's current run (`responses` JOIN `activities`). */
const currentRun = and(eq(activities.id, responses.activityId), eq(activities.runNo, responses.runNo));
const closedActivity = (courseId: string) =>
  and(eq(activities.courseId, courseId), eq(activities.status, 'closed'), isNull(activities.deletedAt));

/**
 * About how many responses are in scope (guests' too; peer reviews are none), as each closed activity counted them when it settled: above STATS_SYNC_MAX_ROWS
 * the caller answers 202 and computes in the background. Rides the sign-in check (routes/stats.ts).
 */
export const statsRowsRead = (db: Database, courseId: string) =>
  read(
    [
      db
        .select({ n: sql<number>`COALESCE(SUM(${activities.responseCount}), 0)` })
        .from(activities)
        .where(and(closedActivity(courseId), ne(activities.kind, 'peer'))),
    ],
    ([[r]]) => r?.n ?? 0,
  );

export const isLargeCourse = (rows: number): boolean => rows > POLICY.STATS_SYNC_MAX_ROWS;

/**
 * A group answer (T-QST-09) counts for every member of the group's D-14 snapshot, not only the sender.
 * Left-joined to `responses`; individual responses (group_id NULL) match no row and keep responses.user_id.
 */
export const groupExpandOn: SQL = and(
  sql`${responses.groupId} IS NOT NULL`,
  eq(activityGroupSnapshots.activityId, responses.activityId),
  eq(activityGroupSnapshots.runNo, responses.runNo),
  eq(activityGroupSnapshots.groupId, responses.groupId),
) as SQL;

/** The activities statistics count: closed, not deleted, no peer reviews (as a WHERE on `activities`). */
const statsActivity = (courseId: string) => and(closedActivity(courseId), ne(activities.kind, 'peer'));

/** Per-student scope: anonymous activities never count (D-05). */
export const attributedActivity = (courseId: string, folder?: string) =>
  and(statsActivity(courseId), eq(activities.anonymous, false), folder === undefined ? undefined : eq(activities.folderId, folder)) as SQL;

/** `correct` and `keyless` of a group of answers, beside its COUNT(*). */
export const answerTally = {
  answered: sql<number>`COUNT(*)`.as('answered'),
  correct: sql<number>`SUM(CASE WHEN ${responses.isCorrect} = 1 THEN 1 ELSE 0 END)`.as('correct'),
  keyless: sql<number>`SUM(CASE WHEN ${responses.isCorrect} IS NULL THEN 1 ELSE 0 END)`.as('keyless'),
};

/**
 * As `answerTally`, but answers whose marks the student may not see count like those without a key (SDD §22.94): the student's own
 * statistics, and the course grade on both sides, so that staff and student get the same one (§22.19).
 */
export const shownTally: typeof answerTally = {
  answered: answerTally.answered,
  correct: sql<number>`SUM(CASE WHEN ${responses.isCorrect} = 1 AND ${keyShown} THEN 1 ELSE 0 END)`.as('correct'),
  keyless: sql<number>`SUM(CASE WHEN ${responses.isCorrect} IS NULL OR NOT ${keyShown} THEN 1 ELSE 0 END)`.as('keyless'),
};

export interface StudentPage {
  cursor?: Cursor | undefined;
  limit: number;
}

const seatKey = sql`COALESCE(${courseMembers.seatNo}, 1000000000)`;
/** The counted students of one page, by seat. */
const onPage = (courseId: string, { cursor }: StudentPage) =>
  and(
    countedStudents(courseId),
    cursor ? or(sql`${seatKey} > ${cursor.k}`, and(sql`${seatKey} = ${cursor.k}`, gt(courseMembers.userId, cursor.id))) : undefined,
  );

/** The ids of `studentStatsRead`'s page as a Postgres array, so what else a page needs goes in the same statement. */
export const studentPageIds = (db: Database, courseId: string, q: StudentPage): SQL => {
  const ids = db
    .select({ id: courseMembers.userId })
    .from(courseMembers)
    .where(onPage(courseId, q))
    .orderBy(seatKey, courseMembers.userId)
    .limit(q.limit);
  return sql`ARRAY(${ids.getSQL()})`;
};

/** T-GRD-01: per student, optionally limited to one folder; cursor-paged by seat. `counts`: which marks are in the correct rate. */
export function studentStatsRead(
  db: Database,
  courseId: string,
  q: StudentPage & { folder?: string | undefined },
  counts = answerTally,
): Read<Page<StudentStats>> {
  const scope = attributedActivity(courseId, q.folder);
  const page = db
    .select({
      user_id: courseMembers.userId,
      display_name: users.displayName,
      student_no: courseMembers.studentNo,
      seat_no: courseMembers.seatNo,
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(onPage(courseId, q))
    .orderBy(seatKey, courseMembers.userId)
    .limit(q.limit + 1)
    .as('page');
  // The course's answers counted once, not once per student.
  const tally = db
    .select({ user_id: sql<string>`COALESCE(${activityGroupSnapshots.userId}, ${responses.userId})`.as('tally_user'), ...counts })
    .from(responses)
    .innerJoin(activities, currentRun)
    .leftJoin(activityGroupSnapshots, groupExpandOn)
    .where(and(scope, inClosedActivities(responses.activityId, courseId), eq(responses.fromGuest, false)))
    .groupBy(sql`1`)
    .as('tally');
  // Items per student (applicable.ts): a draw-group item counts pick / |group|.
  const items = db
    .select({ n: shareCount(sql`SUM(${itemShare('activity_items')})`).as('n') })
    .from(activityItems)
    .innerJoin(activities, eq(activities.id, activityItems.activityId))
    .where(scope);
  const rows = db
    .select({
      id: sql<string>`${page.user_id}`.as('id'),
      user_id: page.user_id,
      display_name: page.display_name,
      student_no: page.student_no,
      seat_no: page.seat_no,
      total_items: sql<number>`(${items.getSQL()})`.as('total_items'),
      answered: sql<number>`COALESCE(${tally.answered}, 0)`.as('answered'),
      correct: sql<number>`COALESCE(${tally.correct}, 0)`.as('correct'),
      keyless: sql<number>`COALESCE(${tally.keyless}, 0)`.as('keyless'),
    })
    .from(page)
    .leftJoin(tally, eq(tally.user_id, page.user_id))
    .orderBy(sql`COALESCE(${page.seat_no}, 1000000000)`, page.user_id);
  return read([rows], ([results]) =>
    toPage(
      results,
      q.limit,
      (r) => r.seat_no ?? 1_000_000_000,
      (r) => ({
        user_id: r.user_id,
        display_name: r.display_name,
        student_no: r.student_no,
        seat_no: r.seat_no,
        total_items: r.total_items,
        answered: r.answered,
        correct: r.correct,
        answer_rate: ratio(r.answered, r.total_items),
        correct_rate: ratio(r.correct, r.answered - r.keyless),
      }),
    ),
  );
}

export async function studentStats(
  env: Env,
  courseId: string,
  q: StudentPage & { folder?: string | undefined },
): Promise<Page<StudentStats>> {
  const db = createDb(env.UNICOU_DB);
  return runRead(db, studentStatsRead(db, courseId, q));
}

/** T-GRD-02: per folder (null = unfiled), anonymous activities included as aggregates. */
export async function folderStats(env: Env, courseId: string) {
  const db = createDb(env.UNICOU_DB);
  const scope = statsActivity(courseId);
  const acts = db
    .select({ folder_id: activities.folderId, n: sql<number>`COUNT(*)`.as('activity_count') })
    .from(activities)
    .where(scope)
    .groupBy(activities.folderId)
    .as('acts');
  // Items per student (applicable.ts) × roster below.
  const items = db
    .select({ folder_id: activities.folderId, n: shareCount(sql`SUM(${itemShare('activity_items')})`).as('item_count') })
    .from(activityItems)
    .innerJoin(activities, eq(activities.id, activityItems.activityId))
    .where(scope)
    .groupBy(activities.folderId)
    .as('items');
  const tally = db
    .select({ folder_id: activities.folderId, ...answerTally })
    .from(responses)
    .innerJoin(activities, currentRun)
    .where(
      and(
        scope,
        inClosedActivities(responses.activityId, courseId),
        notGuest(db),
        countedAnswer(courseId, responses.groupId, responses.userId, responses.fromGuest),
      ),
    )
    .groupBy(activities.folderId)
    .as('tally');
  const [roster, rows] = await runBatch(db, [
    db
      .select({ n: sql<number>`COUNT(*)` })
      .from(courseMembers)
      .where(countedStudents(courseId)),
    db
      .select({
        folder_id: acts.folder_id,
        folder_name: folders.name,
        activities: acts.n,
        items: sql<number>`COALESCE(${items.n}, 0)`.as('items'),
        responses: sql<number>`COALESCE(${tally.answered}, 0)`.as('responses'),
        correct: sql<number>`COALESCE(${tally.correct}, 0)`.as('correct'),
        keyless: sql<number>`COALESCE(${tally.keyless}, 0)`.as('keyless'),
      })
      .from(acts)
      .leftJoin(items, sql`${items.folder_id} IS NOT DISTINCT FROM ${acts.folder_id}`)
      .leftJoin(tally, sql`${tally.folder_id} IS NOT DISTINCT FROM ${acts.folder_id}`)
      .leftJoin(folders, eq(folders.id, acts.folder_id))
      .orderBy(sql`COALESCE(${folders.sort}, 1000000000)`, acts.folder_id),
  ]);
  const n = roster[0]?.n ?? 0;
  return {
    roster_count: n,
    results: rows.map((r) => ({
      folder_id: r.folder_id,
      folder_name: r.folder_name,
      activities: r.activities,
      items: r.items,
      responses: r.responses,
      answer_rate: ratio(r.responses, r.items * n),
      correct_rate: ratio(r.correct, r.responses - r.keyless),
    })),
  };
}

const closedSheet = (courseId: string) =>
  and(eq(attendanceSessions.courseId, courseId), eq(attendanceSessions.status, 'closed'), isNull(attendanceSessions.deletedAt));

/** How many sheets of the course count, and the records on them of the students in the Postgres array `userIds`. */
export function attendanceTallyRead(db: Database, courseId: string, userIds: SQL) {
  const ar = attendanceRecords;
  const count = (status: string) => sql<number>`SUM(CASE WHEN ${ar.status} = ${status} THEN 1 ELSE 0 END)`.as(status);
  return read(
    [
      db
        .select({ n: sql<number>`COUNT(*)` })
        .from(attendanceSessions)
        .where(closedSheet(courseId)),
      db
        .select({ user_id: ar.userId, on_time: count('on_time'), late: count('late'), absent: count('absent'), leave: count('leave') })
        .from(ar)
        .innerJoin(attendanceSessions, eq(attendanceSessions.id, ar.attendanceId))
        .where(and(closedSheet(courseId), inClosedSheets(ar.attendanceId, courseId), sql`${ar.userId} = ANY(${userIds})`))
        .groupBy(ar.userId),
    ],
    ([sessions, rows]) => ({ closed: sessions[0]?.n ?? 0, byUser: new Map(rows.map((r) => [r.user_id, r])) }),
  );
}

/** T-GRD-04: one row per student — attendance + answering, cursor-paged by seat. */
export function summaryStatsRead(db: Database, courseId: string, q: StudentPage) {
  const parts = readTogether({
    answering: studentStatsRead(db, courseId, q),
    attendance: attendanceTallyRead(db, courseId, studentPageIds(db, courseId, q)),
  });
  const of = (rows: readonly unknown[]) => {
    const {
      answering,
      attendance: { closed, byUser },
    } = parts.of(rows);
    return {
      closed_sessions: closed,
      results: answering.results.map((r) => {
        const a = byUser.get(r.user_id) ?? { on_time: 0, late: 0, absent: 0, leave: 0 };
        return {
          ...r,
          on_time: a.on_time,
          late: a.late,
          absent: a.absent,
          leave: a.leave,
          attendance_rate: ratio(a.on_time + a.late, closed),
        };
      }),
      next_cursor: answering.next_cursor,
    };
  };
  return { statements: parts.statements, of };
}

export async function summaryStats(env: Env, courseId: string, q: StudentPage) {
  const db = createDb(env.UNICOU_DB);
  return runRead(db, summaryStatsRead(db, courseId, q));
}

/**
 * Background computation for the 202 path (UNICOU_EXPORT_QUEUE consumer). Computes the exact page the request
 * asked for (limit + cursor): the result is stored under that request's cache key, so computing another
 * page there would hand the client the wrong rows and a cursor that loops.
 */
export async function computeStatsRoute(env: Env, routeId: string, courseId: string, search: URLSearchParams): Promise<unknown> {
  const rawCursor = search.get('cursor');
  const cursor = rawCursor ? decodeCursor(rawCursor) : null;
  if (rawCursor && cursor === null) return null; // the route validated it; a bad one never gets here
  const page = {
    limit: Math.min(Number(search.get('limit') ?? POLICY.PAGE_LIMIT_DEFAULT) || POLICY.PAGE_LIMIT_DEFAULT, POLICY.PAGE_LIMIT_MAX),
    ...(cursor ? { cursor } : {}),
  };
  const folder = search.get('folder');
  switch (routeId) {
    case 'stats-folders':
      return folderStats(env, courseId);
    case 'stats-students':
      return studentStats(env, courseId, { ...page, ...(folder ? { folder } : {}) });
    case 'stats-summary':
      return summaryStats(env, courseId, page);
    default:
      return null;
  }
}
