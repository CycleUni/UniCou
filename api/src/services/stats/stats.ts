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
import type { Env } from '../../env';
import { type Cursor, decodeCursor, type Page, toPage } from '../../lib/cursor';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { itemShare, shareCount } from './applicable';
import { countedResponse, countedStudents } from '../roster/counted';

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

/** Responses in scope; above STATS_SYNC_MAX_ROWS the caller answers 202 and computes in the background. */
export async function statsRowCount(env: Env, courseId: string): Promise<number> {
  const db = createDb(env.UNICOU_DB);
  const [r] = await db
    .select({ n: sql<number>`COUNT(*)` })
    .from(responses)
    .innerJoin(activities, and(eq(activities.id, responses.activityId), eq(activities.runNo, responses.runNo)))
    .where(and(eq(activities.courseId, courseId), eq(activities.status, 'closed'), isNull(activities.deletedAt), notGuest(db)));
  return r?.n ?? 0;
}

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

/** Closed, non-deleted, non-peer activities of the course (the `acts` CTE). */
const closedActs = (db: Database, courseId: string, extra?: SQL) =>
  db.$with('acts').as(
    db
      .select({ id: activities.id, run_no: activities.runNo, folder_id: activities.folderId })
      .from(activities)
      .where(
        and(
          eq(activities.courseId, courseId),
          eq(activities.status, 'closed'),
          isNull(activities.deletedAt),
          ne(activities.kind, 'peer'),
          extra,
        ),
      ),
  );

/** Per-student scope: anonymous activities never count (D-05). */
export const attributedActs = (db: Database, courseId: string, folder?: string) =>
  closedActs(db, courseId, and(eq(activities.anonymous, false), folder === undefined ? undefined : eq(activities.folderId, folder)));

/** T-GRD-01: per student, optionally limited to one folder; cursor-paged by seat. */
export async function studentStats(
  env: Env,
  courseId: string,
  q: { folder?: string | undefined; cursor?: Cursor | undefined; limit: number },
): Promise<Page<StudentStats>> {
  const db = createDb(env.UNICOU_DB);
  const acts = attributedActs(db, courseId, q.folder);
  // Items per student (applicable.ts): a draw-group item counts pick / |group|.
  const items = db.$with('items').as(
    db
      .select({ id: activityItems.id, share: sql<number>`${itemShare('activity_items')}`.as('share') })
      .from(activityItems)
      .innerJoin(acts, eq(acts.id, activityItems.activityId)),
  );
  const resp = db.$with('resp').as(
    db
      .select({
        user_id: sql<string>`COALESCE(${activityGroupSnapshots.userId}, ${responses.userId})`.as('user_id'),
        is_correct: responses.isCorrect,
      })
      .from(responses)
      .innerJoin(acts, and(eq(acts.id, responses.activityId), eq(acts.run_no, responses.runNo)))
      .leftJoin(activityGroupSnapshots, groupExpandOn),
  );
  const key = sql`COALESCE(${courseMembers.seatNo}, 1000000000)`;
  const mine = sql`${resp.user_id} = ${courseMembers.userId}`;
  const results = await db
    .with(acts, items, resp)
    .select({
      id: sql<string>`${courseMembers.userId}`.as('id'),
      user_id: courseMembers.userId,
      display_name: users.displayName,
      student_no: courseMembers.studentNo,
      seat_no: courseMembers.seatNo,
      total_items: sql<number>`(SELECT ${shareCount(sql`SUM(${items.share})`)} FROM ${items})`.as('total_items'),
      answered: sql<number>`(SELECT COUNT(*) FROM ${resp} WHERE ${mine})`.as('answered'),
      correct: sql<number>`(SELECT COUNT(*) FROM ${resp} WHERE ${mine} AND ${resp.is_correct} = 1)`.as('correct'),
      keyless: sql<number>`(SELECT COUNT(*) FROM ${resp} WHERE ${mine} AND ${resp.is_correct} IS NULL)`.as('keyless'),
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(
      and(
        countedStudents(courseId),
        q.cursor ? or(sql`${key} > ${q.cursor.k}`, and(sql`${key} = ${q.cursor.k}`, gt(courseMembers.userId, q.cursor.id))) : undefined,
      ),
    )
    .orderBy(key, courseMembers.userId)
    .limit(q.limit + 1);
  return toPage(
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
  );
}

/** T-GRD-02: per folder (null = unfiled), anonymous activities included as aggregates. */
export async function folderStats(env: Env, courseId: string) {
  const db = createDb(env.UNICOU_DB);
  const acts = closedActs(db, courseId);
  const resp = db.$with('resp').as(
    db
      .select({ folder_id: acts.folder_id, is_correct: responses.isCorrect })
      .from(responses)
      .innerJoin(acts, and(eq(acts.id, responses.activityId), eq(acts.run_no, responses.runNo)))
      .where(and(notGuest(db), countedResponse(courseId, responses.groupId, responses.userId))),
  );
  const same = sql`${resp.folder_id} IS NOT DISTINCT FROM ${acts.folder_id}`;
  const [roster, rows] = await runBatch(db, [
    db
      .select({ n: sql<number>`COUNT(*)` })
      .from(courseMembers)
      .where(countedStudents(courseId)),
    db
      .with(acts, resp)
      .select({
        folder_id: acts.folder_id,
        folder_name: folders.name,
        activities: sql<number>`COUNT(DISTINCT ${acts.id})`.as('activities'),
        // Items per student (applicable.ts) × roster below.
        items:
          sql<number>`(SELECT ${shareCount(sql`SUM(${itemShare('activity_items')})`)} FROM ${activityItems} JOIN ${acts} x ON x.id = ${activityItems.activityId} WHERE x.folder_id IS NOT DISTINCT FROM ${acts.folder_id})`.as(
            'items',
          ),
        responses: sql<number>`(SELECT COUNT(*) FROM ${resp} WHERE ${same})`.as('responses'),
        correct: sql<number>`(SELECT COUNT(*) FROM ${resp} WHERE ${same} AND ${resp.is_correct} = 1)`.as('correct'),
        keyless: sql<number>`(SELECT COUNT(*) FROM ${resp} WHERE ${same} AND ${resp.is_correct} IS NULL)`.as('keyless'),
      })
      .from(acts)
      .leftJoin(folders, eq(folders.id, acts.folder_id))
      .groupBy(acts.folder_id, folders.name, folders.sort)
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

/** T-GRD-04: one row per student — attendance + answering, cursor-paged by seat. */
export async function summaryStats(env: Env, courseId: string, q: { cursor?: Cursor | undefined; limit: number }) {
  const answering = await studentStats(env, courseId, q);
  const ids = answering.results.map((r) => r.user_id);
  const db = createDb(env.UNICOU_DB);
  const ar = attendanceRecords;
  const closedSheet = and(
    eq(attendanceSessions.courseId, courseId),
    eq(attendanceSessions.status, 'closed'),
    isNull(attendanceSessions.deletedAt),
  );
  const [sessions, att] = await runBatch(db, [
    db
      .select({ n: sql<number>`COUNT(*)` })
      .from(attendanceSessions)
      .where(closedSheet),
    db
      .select({
        user_id: ar.userId,
        on_time: sql<number>`SUM(CASE WHEN ${ar.status} = 'on_time' THEN 1 ELSE 0 END)`.as('on_time'),
        late: sql<number>`SUM(CASE WHEN ${ar.status} = 'late' THEN 1 ELSE 0 END)`.as('late'),
        absent: sql<number>`SUM(CASE WHEN ${ar.status} = 'absent' THEN 1 ELSE 0 END)`.as('absent'),
        leave: sql<number>`SUM(CASE WHEN ${ar.status} = 'leave' THEN 1 ELSE 0 END)`.as('leave'),
      })
      .from(ar)
      .innerJoin(attendanceSessions, eq(attendanceSessions.id, ar.attendanceId))
      .where(and(closedSheet, inList(ar.userId, ids)))
      .groupBy(ar.userId),
  ]);
  const closed = sessions[0]?.n ?? 0;
  const byUser = new Map(att.map((r) => [r.user_id, r]));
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
