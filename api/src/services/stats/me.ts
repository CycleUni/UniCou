/**
 * A student's own history (S-ATT-03, S-GRD-01; T-CRS-08 / D-19 gate enforced by the route).
 * Same rules as the staff statistics (stats.ts): only `closed`, non-deleted activities and sheets count;
 * anonymous activities are excluded from per-student numbers (D-05); GPS coordinates are never returned.
 */
import { and, desc, eq, isNull, sql } from 'drizzle-orm';
import {
  activities,
  activityGroupSnapshots,
  activityItems,
  attendanceRecords,
  attendanceSessions,
  createDb,
  folders,
  responses,
  type Database,
} from '../../db';
import { read, runRead } from '../../db/read';
import type { Env } from '../../env';
import { attributedActivity, groupExpandOn } from './stats';
import { inAnswersOf, keyShown } from './scope';
import { itemShare, shareCount } from './applicable';

const ratio = (num: number, den: number): number | null => (den > 0 ? Math.round((num / den) * 10_000) / 10_000 : null);

interface AttendanceRow {
  id: string;
  title: string;
  mode: string;
  opened_at: number | null;
  closed_at: number | null;
  status: string | null;
  leave_type: string | null;
  checked_in_at: number | null;
}

/** S-ATT-03: every settled sheet of the course (newest first) with this student's record. */
export async function myAttendance(env: Env, courseId: string, userId: string) {
  const s = attendanceSessions;
  const ar = attendanceRecords;
  const results: AttendanceRow[] = await createDb(env.UNICOU_DB)
    .select({
      id: s.id,
      title: s.title,
      mode: s.mode,
      opened_at: s.openedAt,
      closed_at: s.closedAt,
      status: ar.status,
      leave_type: ar.leaveType,
      checked_in_at: ar.checkedInAt,
    })
    .from(s)
    .leftJoin(ar, and(eq(ar.attendanceId, s.id), eq(ar.userId, userId)))
    .where(and(eq(s.courseId, courseId), eq(s.status, 'closed'), isNull(s.deletedAt)))
    .orderBy(desc(sql`COALESCE(${s.openedAt}, ${s.createdAt})`), desc(s.id));
  const counts = { on_time: 0, late: 0, absent: 0, leave: 0 };
  for (const r of results) if (r.status !== null && r.status in counts) counts[r.status as keyof typeof counts]++;
  return {
    summary: {
      closed_sessions: results.length,
      ...counts,
      attendance_rate: ratio(counts.on_time + counts.late, results.length),
    },
    results: results.map((r) => ({
      attendance_id: r.id,
      title: r.title,
      mode: r.mode,
      opened_at: r.opened_at,
      closed_at: r.closed_at,
      // null: no record (the student was not on the roster when the sheet was taken)
      status: r.status,
      leave_type: r.leave_type,
      checked_in_at: r.checked_in_at,
    })),
  };
}

/** As `answerTally` (stats.ts), but answers whose marks the student may not see count like those without a key (SDD §22.89). */
const ownTally = {
  answered: sql<number>`COUNT(*)`.as('answered'),
  correct: sql<number>`SUM(CASE WHEN ${responses.isCorrect} = 1 AND ${keyShown} THEN 1 ELSE 0 END)`.as('correct'),
  keyless: sql<number>`SUM(CASE WHEN ${responses.isCorrect} IS NULL OR NOT ${keyShown} THEN 1 ELSE 0 END)`.as('keyless'),
};

/** S-GRD-01: own answering and attendance rates, overall and per folder. */
export async function myStats(env: Env, courseId: string, userId: string) {
  const db = createDb(env.UNICOU_DB);
  return runRead(db, myStatsRead(db, courseId, userId));
}

export function myStatsRead(db: Database, courseId: string, userId: string) {
  const scope = attributedActivity(courseId);
  const items = db
    // Items per student (applicable.ts).
    .select({ folder_id: activities.folderId, n: shareCount(sql`SUM(${itemShare('activity_items')})`).as('n') })
    .from(activityItems)
    .innerJoin(activities, eq(activities.id, activityItems.activityId))
    .where(scope)
    .groupBy(activities.folderId)
    .as('items');
  const resp = db
    .select({ folder_id: activities.folderId, ...ownTally })
    .from(responses)
    .innerJoin(activities, and(eq(activities.id, responses.activityId), eq(activities.runNo, responses.runNo)))
    .leftJoin(activityGroupSnapshots, groupExpandOn)
    .where(
      and(
        scope,
        inAnswersOf(responses.id, courseId, userId),
        sql`COALESCE(${activityGroupSnapshots.userId}, ${responses.userId}) = ${userId}`,
      ),
    )
    .groupBy(activities.folderId)
    .as('resp');
  const s = attendanceSessions;
  const ar = attendanceRecords;
  const folderRead = db
    .select({
      folder_id: items.folder_id,
      folder_name: folders.name,
      total_items: items.n,
      answered: sql<number>`COALESCE(${resp.answered}, 0)`.as('answered'),
      correct: sql<number>`COALESCE(${resp.correct}, 0)`.as('correct'),
      keyless: sql<number>`COALESCE(${resp.keyless}, 0)`.as('keyless'),
    })
    .from(items)
    .leftJoin(resp, sql`${resp.folder_id} IS NOT DISTINCT FROM ${items.folder_id}`)
    .leftJoin(folders, eq(folders.id, items.folder_id))
    .orderBy(sql`COALESCE(${folders.sort}, 1000000000)`, items.folder_id);
  const attendance = db
    .select({
      closed_sessions: sql<number>`COUNT(*)`.as('closed_sessions'),
      on_time: sql<number>`COALESCE(SUM(CASE WHEN ${ar.status} = 'on_time' THEN 1 ELSE 0 END), 0)`.as('on_time'),
      late: sql<number>`COALESCE(SUM(CASE WHEN ${ar.status} = 'late' THEN 1 ELSE 0 END), 0)`.as('late'),
      absent: sql<number>`COALESCE(SUM(CASE WHEN ${ar.status} = 'absent' THEN 1 ELSE 0 END), 0)`.as('absent'),
      leave: sql<number>`COALESCE(SUM(CASE WHEN ${ar.status} = 'leave' THEN 1 ELSE 0 END), 0)`.as('leave'),
    })
    .from(s)
    .leftJoin(ar, and(eq(ar.attendanceId, s.id), eq(ar.userId, userId)))
    .where(and(eq(s.courseId, courseId), eq(s.status, 'closed'), isNull(s.deletedAt)));
  return read([folderRead, attendance], ([folderRows, att]) => myStatsOf(folderRows, att[0]));
}

interface FolderRow {
  folder_id: string | null;
  folder_name: string | null;
  total_items: number;
  answered: number;
  correct: number;
  keyless: number;
}
interface AttendanceTally {
  closed_sessions: number;
  on_time: number;
  late: number;
  absent: number;
  leave: number;
}

function myStatsOf(folderRows: readonly FolderRow[], att: AttendanceTally | undefined) {
  const sum = folderRows.reduce(
    (acc, f) => ({
      total_items: acc.total_items + f.total_items,
      answered: acc.answered + f.answered,
      correct: acc.correct + f.correct,
      keyless: acc.keyless + f.keyless,
    }),
    { total_items: 0, answered: 0, correct: 0, keyless: 0 },
  );
  const a = att ?? { closed_sessions: 0, on_time: 0, late: 0, absent: 0, leave: 0 };
  return {
    total_items: sum.total_items,
    answered: sum.answered,
    correct: sum.correct,
    answer_rate: ratio(sum.answered, sum.total_items),
    correct_rate: ratio(sum.correct, sum.answered - sum.keyless),
    closed_sessions: a.closed_sessions,
    on_time: a.on_time,
    late: a.late,
    absent: a.absent,
    leave: a.leave,
    attendance_rate: ratio(a.on_time + a.late, a.closed_sessions),
    folders: folderRows.map((f) => ({
      folder_id: f.folder_id,
      folder_name: f.folder_name,
      total_items: f.total_items,
      answered: f.answered,
      correct: f.correct,
      answer_rate: ratio(f.answered, f.total_items),
      correct_rate: ratio(f.correct, f.answered - f.keyless),
    })),
  };
}
