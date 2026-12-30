/**
 * Attendance statistics (T-ATT-06), the table of the whole class and its files (T-ATT-07). Only `closed`, non-deleted
 * sheets count (SDD §10.6: live sheets are "in progress, counted when settled").
 */
import { and, asc, count, eq, isNull, sql } from 'drizzle-orm';
import { attendanceRecords, attendanceSessions, courseMembers, createDb, users, runBatch } from '../../db';
import type { Env } from '../../env';
import { toCsv } from '../../lib/csv';
import { read, readTogether, runRead } from '../../db/read';
import { inProgressNote, liveUnitsRead } from '../live/inProgress';
import { countedStudents } from '../roster/counted';
import { localized, type UiLocale } from '../../lib/localeText';
import { localeOf } from '../accounts/users';
import { audit, type RequestMeta } from '../admin/audit';
import { attendanceRate, type AttendanceCounts } from './rate';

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
    results: (rows as (Omit<StudentRow, 'email'> & AttendanceCounts)[]).map((r) => ({ ...r, attendance_rate: attendanceRate(r) })),
  };
}

type Status = typeof attendanceRecords.$inferSelect.status;
interface Mark {
  status: Status;
  leave_type: string | null;
}

/**
 * Students x closed sheets (oldest first): what the table in the app (`attendanceMatrix`) and both files (`attendanceRows`) are
 * made of, so they cannot say different things. A null mark: no record, the student was not on the roster of that sheet.
 */
async function attendanceTable(env: Env, courseId: string) {
  const db = createDb(env.UNICOU_DB);
  const s = attendanceSessions;
  const ar = attendanceRecords;
  const cm = courseMembers;
  const { rows, in_progress } = await runRead(
    db,
    readTogether({
      in_progress: liveUnitsRead(db, courseId),
      rows: read(
        [
          db
            .select({ id: s.id, title: s.title, mode: s.mode, opened_at: s.openedAt })
            .from(s)
            .where(closedOf(courseId))
            .orderBy(sql`COALESCE(${s.openedAt}, ${s.createdAt})`, asc(s.id)),
          db
            .select({
              user_id: cm.userId,
              display_name: users.displayName,
              email: users.email,
              student_no: cm.studentNo,
              seat_no: cm.seatNo,
            })
            .from(cm)
            .innerJoin(users, eq(users.id, cm.userId))
            .where(countedStudents(courseId))
            .orderBy(seatKey, asc(cm.userId)),
          db
            .select({ attendance_id: ar.attendanceId, user_id: ar.userId, status: ar.status, leave_type: ar.leaveType })
            .from(ar)
            .innerJoin(s, eq(s.id, ar.attendanceId))
            .where(closedOf(courseId)),
        ],
        ([sheets, students, records]) => ({ sheets, students, records }),
      ),
    }),
  );
  const records = new Map<string, Mark>(rows.records.map((r) => [`${r.attendance_id}:${r.user_id}`, r]));
  const students = rows.students.map((student: StudentRow) => {
    const totals: AttendanceCounts = { on_time: 0, late: 0, absent: 0, leave: 0 };
    const marks = rows.sheets.map((sheet) => {
      const mark = records.get(`${sheet.id}:${student.user_id}`) ?? null;
      if (mark !== null) totals[mark.status] += 1;
      return mark;
    });
    return { ...student, marks, totals };
  });
  return { in_progress, sheets: rows.sheets, students };
}

/** GET /courses/{cid}/attendance/matrix. Neither addresses nor the reason of a leave: the page does not show them. */
export async function attendanceMatrix(env: Env, courseId: string) {
  const { in_progress, sheets, students } = await attendanceTable(env, courseId);
  return {
    in_progress,
    sheets,
    students: students.map((st) => ({
      user_id: st.user_id,
      display_name: st.display_name,
      student_no: st.student_no,
      seat_no: st.seat_no,
      marks: st.marks.map((m) => m?.status ?? null),
      ...st.totals,
      attendance_rate: attendanceRate(st.totals),
    })),
  };
}

/** Words of a cell, paired by locale; the Chinese variants of the statuses are the historical output. */
const LABEL: Record<UiLocale, Record<Status | 'not_on_roster' | 'rate', string>> = {
  'zh-TW': { on_time: '準時', late: '遲到', absent: '未到', leave: '請假', not_on_roster: '不在名單', rate: '出席率（%）' },
  en: { on_time: 'On time', late: 'Late', absent: 'Absent', leave: 'Leave', not_on_roster: 'Not on roster', rate: 'Attendance rate (%)' },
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

/**
 * The rows of the file, shared by the sync CSV and the export pipeline: a line saying so while something is still in progress,
 * the header, then one row per active student.
 */
export async function attendanceRows(env: Env, courseId: string, locale: UiLocale = 'zh-TW'): Promise<unknown[][]> {
  const label = localized(locale, LABEL['zh-TW'], LABEL.en);
  const { in_progress, sheets, students } = await attendanceTable(env, courseId);
  const cell = (m: Mark | null): string => {
    if (m === null) return label.not_on_roster;
    // The leave type is entered by staff and passes through as given.
    return m.status === 'leave' && m.leave_type
      ? localized(locale, `${label.leave}（${m.leave_type}）`, `${label.leave} (${m.leave_type})`)
      : label[m.status];
  };
  const header = [
    ...localized(locale, STUDENT_HEADER['zh-TW'], STUDENT_HEADER.en),
    ...sheets.map((s) => s.title),
    label.on_time,
    label.late,
    label.absent,
    label.leave,
    label.rate,
  ];
  const percent = (rate: number | null) => (rate === null ? null : Math.round(rate * 10_000) / 100);
  const body = students.map((st) => [
    ...[st.seat_no, st.student_no, st.display_name, st.email],
    ...st.marks.map(cell),
    ...[st.totals.on_time, st.totals.late, st.totals.absent, st.totals.leave, percent(attendanceRate(st.totals))],
  ]);
  return [...(in_progress ? [[inProgressNote(locale)]] : []), header, ...body];
}
