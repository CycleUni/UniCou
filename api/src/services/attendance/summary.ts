/**
 * Attendance statistics (T-ATT-06) and synchronous CSV export (T-ATT-07). Only `closed`, non-deleted
 * sheets count (SDD §10.6: live sheets are "in progress, counted when settled").
 */
import { and, asc, count, eq, isNull, sql } from 'drizzle-orm';
import { attendanceRecords, attendanceSessions, courseMembers, createDb, users } from '../../db';
import type { Env } from '../../env';
import { toCsv } from '../../lib/csv';

interface StudentRow {
  user_id: string;
  display_name: string;
  email: string;
  student_no: string | null;
  seat_no: number | null;
}

const closedOf = (courseId: string) =>
  and(eq(attendanceSessions.courseId, courseId), eq(attendanceSessions.status, 'closed'), isNull(attendanceSessions.deletedAt));
const activeStudents = (courseId: string) =>
  and(eq(courseMembers.courseId, courseId), eq(courseMembers.courseRole, 'student'), eq(courseMembers.status, 'active'));
const seatKey = sql`COALESCE(${courseMembers.seatNo}, 1000000000)`;

export async function attendanceSummary(env: Env, courseId: string) {
  const db = createDb(env.UNICOU_DB);
  const s = attendanceSessions;
  const ar = attendanceRecords;
  const cm = courseMembers;
  // Aliased: the four expressions render identically, and unnamed result columns with the same name collapse in D1 raw().
  const tally = (status: string) => sql<number>`COALESCE(SUM(${ar.status} = ${status}), 0)`.as(status);
  const [sessions, rows] = await db.batch([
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
      .where(activeStudents(courseId))
      .groupBy(cm.userId)
      .orderBy(seatKey, asc(cm.userId)),
  ]);
  return {
    closed_sessions: sessions[0]?.n ?? 0,
    results: rows as (StudentRow & { on_time: number; late: number; absent: number; leave: number })[],
  };
}

const LABEL: Record<string, string> = { on_time: '準時', late: '遲到', absent: '未到', leave: '請假' };

/** One row per active student, one column per closed sheet (oldest first), then totals. UTF-8 BOM, formula-safe. */
export async function attendanceCsv(env: Env, courseId: string): Promise<string> {
  return toCsv(await attendanceRows(env, courseId));
}

/** Header + one row per active student (shared by the sync CSV and the export pipeline). */
export async function attendanceRows(env: Env, courseId: string): Promise<unknown[][]> {
  const db = createDb(env.UNICOU_DB);
  const s = attendanceSessions;
  const ar = attendanceRecords;
  const cm = courseMembers;
  const [sessions, students, recordRows] = await db.batch([
    db
      .select({ id: s.id, title: s.title })
      .from(s)
      .where(closedOf(courseId))
      .orderBy(sql`COALESCE(${s.openedAt}, ${s.createdAt})`, asc(s.id)),
    db
      .select({ user_id: cm.userId, display_name: users.displayName, email: users.email, student_no: cm.studentNo, seat_no: cm.seatNo })
      .from(cm)
      .innerJoin(users, eq(users.id, cm.userId))
      .where(activeStudents(courseId))
      .orderBy(seatKey, asc(cm.userId)),
    db
      .select({ attendance_id: ar.attendanceId, user_id: ar.userId, status: ar.status, leave_type: ar.leaveType })
      .from(ar)
      .innerJoin(s, eq(s.id, ar.attendanceId))
      .where(closedOf(courseId)),
  ]);
  const records = new Map<string, { status: string; leave_type: string | null }>();
  for (const r of recordRows) records.set(`${r.attendance_id}:${r.user_id}`, r);

  const header = ['座號', '學號', '姓名', 'Email', ...sessions.map((s) => s.title), '準時', '遲到', '未到', '請假'];
  const body = students.map((st) => {
    const totals = { on_time: 0, late: 0, absent: 0, leave: 0 } as Record<string, number>;
    const cells = sessions.map((s) => {
      const r = records.get(`${s.id}:${st.user_id}`);
      if (!r) return '';
      totals[r.status] = (totals[r.status] ?? 0) + 1;
      return r.status === 'leave' && r.leave_type ? `${LABEL.leave ?? ''}（${r.leave_type}）` : (LABEL[r.status] ?? r.status);
    });
    return [st.seat_no, st.student_no, st.display_name, st.email, ...cells, totals.on_time, totals.late, totals.absent, totals.leave];
  });
  return [header, ...body];
}
