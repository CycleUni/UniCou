/**
 * Attendance statistics (T-ATT-06) and synchronous CSV export (T-ATT-07). Only `closed`, non-deleted
 * sheets count (SDD §10.6: live sheets are "in progress, counted when settled").
 */
import { and, asc, count, eq, isNull, sql } from 'drizzle-orm';
import { attendanceRecords, attendanceSessions, courseMembers, createDb, users, runBatch } from '../../db';
import type { Env } from '../../env';
import { toCsv } from '../../lib/csv';
import { countedStudents } from '../roster/counted';
import { localized, type UiLocale } from '../../lib/localeText';
import { localeOf } from '../accounts/users';
import { audit, type RequestMeta } from '../admin/audit';

interface StudentRow {
  user_id: string;
  display_name: string;
  email: string;
  student_no: string | null;
  seat_no: number | null;
}

const closedOf = (courseId: string) =>
  and(eq(attendanceSessions.courseId, courseId), eq(attendanceSessions.status, 'closed'), isNull(attendanceSessions.deletedAt));
const seatKey = sql`COALESCE(${courseMembers.seatNo}, 1000000000)`;

export async function attendanceSummary(env: Env, courseId: string) {
  const db = createDb(env.UNICOU_DB);
  const s = attendanceSessions;
  const ar = attendanceRecords;
  const cm = courseMembers;
  // Aliased: the four expressions render identically, and unnamed result columns with the same name collapse in D1 raw().
  const tally = (status: string) => sql<number>`COALESCE(SUM(CASE WHEN ${ar.status} = ${status} THEN 1 ELSE 0 END), 0)`.as(status);
  const [sessions, rows] = await runBatch(db, [
    db.select({ n: count() }).from(s).where(closedOf(courseId)),
    db
      .select({
        user_id: cm.userId,
        display_name: users.displayName,
        student_no: cm.studentNo,
        seat_no: cm.seatNo,
        on_time: tally('on_time'),
        late: tally('late'),
        absent: tally('absent'),
        leave: tally('leave'),
      })
      .from(cm)
      .innerJoin(users, eq(users.id, cm.userId))
      .leftJoin(s, and(eq(s.courseId, cm.courseId), eq(s.status, 'closed'), isNull(s.deletedAt)))
      .leftJoin(ar, and(eq(ar.attendanceId, s.id), eq(ar.userId, cm.userId)))
      .where(countedStudents(courseId))
      .groupBy(cm.userId, users.displayName, cm.studentNo, cm.seatNo)
      .orderBy(seatKey, asc(cm.userId)),
  ]);
  return {
    closed_sessions: sessions[0]?.n ?? 0,
    results: rows as (StudentRow & { on_time: number; late: number; absent: number; leave: number })[],
  };
}

/** Attendance status labels, paired by locale; the Chinese variants are the historical output. */
const LABEL: Record<UiLocale, Record<string, string>> = {
  'zh-TW': { on_time: '準時', late: '遲到', absent: '未到', leave: '請假' },
  en: { on_time: 'On time', late: 'Late', absent: 'Absent', leave: 'Leave' },
};

/** Student identity column titles, paired by locale. */
const STUDENT_HEADER: Record<UiLocale, string[]> = {
  'zh-TW': ['座號', '學號', '姓名', 'Email'],
  en: ['Seat no.', 'Student no.', 'Name', 'Email'],
};

/**
 * One row per active student, one column per closed sheet (oldest first), then totals. UTF-8 BOM, formula-safe.
 * The file names every student, so it only leaves once the audit row of who took it is written.
 */
export async function attendanceCsv(env: Env, courseId: string, actorId: string, meta: RequestMeta): Promise<string> {
  // The file is generated in the requesting operator's locale, read from their account.
  const csv = toCsv(await attendanceRows(env, courseId, await localeOf(env, actorId)));
  await audit(env, { actorId, courseId, action: 'attendance.export', targetType: 'course', targetId: courseId, ...meta });
  return csv;
}

/** Header + one row per active student (shared by the sync CSV and the export pipeline). */
export async function attendanceRows(env: Env, courseId: string, locale: UiLocale = 'zh-TW'): Promise<unknown[][]> {
  const label = localized(locale, LABEL['zh-TW'], LABEL.en);
  const db = createDb(env.UNICOU_DB);
  const s = attendanceSessions;
  const ar = attendanceRecords;
  const cm = courseMembers;
  const [sessions, students, recordRows] = await runBatch(db, [
    db
      .select({ id: s.id, title: s.title })
      .from(s)
      .where(closedOf(courseId))
      .orderBy(sql`COALESCE(${s.openedAt}, ${s.createdAt})`, asc(s.id)),
    db
      .select({ user_id: cm.userId, display_name: users.displayName, email: users.email, student_no: cm.studentNo, seat_no: cm.seatNo })
      .from(cm)
      .innerJoin(users, eq(users.id, cm.userId))
      .where(countedStudents(courseId))
      .orderBy(seatKey, asc(cm.userId)),
    db
      .select({ attendance_id: ar.attendanceId, user_id: ar.userId, status: ar.status, leave_type: ar.leaveType })
      .from(ar)
      .innerJoin(s, eq(s.id, ar.attendanceId))
      .where(closedOf(courseId)),
  ]);
  const records = new Map<string, { status: string; leave_type: string | null }>();
  for (const r of recordRows) records.set(`${r.attendance_id}:${r.user_id}`, r);

  const header = [
    ...localized(locale, STUDENT_HEADER['zh-TW'], STUDENT_HEADER.en),
    ...sessions.map((s) => s.title),
    label.on_time,
    label.late,
    label.absent,
    label.leave,
  ];
  const body = students.map((st) => {
    const totals = { on_time: 0, late: 0, absent: 0, leave: 0 } as Record<string, number>;
    const cells = sessions.map((s) => {
      const r = records.get(`${s.id}:${st.user_id}`);
      if (!r) return '';
      totals[r.status] = (totals[r.status] ?? 0) + 1;
      // The leave type is entered by staff and passes through as given.
      return r.status === 'leave' && r.leave_type
        ? localized(locale, `${label.leave ?? ''}（${r.leave_type}）`, `${label.leave ?? ''} (${r.leave_type})`)
        : (label[r.status] ?? r.status);
    });
    return [st.seat_no, st.student_no, st.display_name, st.email, ...cells, totals.on_time, totals.late, totals.absent, totals.leave];
  });
  return [header, ...body];
}
