/**
 * Attendance statistics (T-ATT-06) and synchronous CSV export (T-ATT-07). Only `closed`, non-deleted
 * sheets count (SDD §10.6: live sheets are "in progress, counted when settled").
 */
import type { Env } from '../../env';
import { toCsv } from '../../lib/csv';

interface StudentRow {
  user_id: string;
  display_name: string;
  email: string;
  student_no: string | null;
  seat_no: number | null;
}

export async function attendanceSummary(env: Env, courseId: string) {
  const [sessions, rows] = await env.DB.batch([
    env.DB.prepare(`SELECT COUNT(*) AS n FROM attendance_sessions WHERE course_id = ? AND status = 'closed' AND deleted_at IS NULL`).bind(
      courseId,
    ),
    env.DB.prepare(
      `SELECT cm.user_id, u.display_name, cm.student_no, cm.seat_no,
              COALESCE(SUM(ar.status = 'on_time'), 0) AS on_time,
              COALESCE(SUM(ar.status = 'late'), 0)    AS late,
              COALESCE(SUM(ar.status = 'absent'), 0)  AS absent,
              COALESCE(SUM(ar.status = 'leave'), 0)   AS leave
         FROM course_members cm
         JOIN users u ON u.id = cm.user_id
         LEFT JOIN attendance_sessions s ON s.course_id = cm.course_id AND s.status = 'closed' AND s.deleted_at IS NULL
         LEFT JOIN attendance_records ar ON ar.attendance_id = s.id AND ar.user_id = cm.user_id
        WHERE cm.course_id = ? AND cm.course_role = 'student' AND cm.status = 'active'
        GROUP BY cm.user_id
        ORDER BY COALESCE(cm.seat_no, 1000000000), cm.user_id`,
    ).bind(courseId),
  ]);
  return {
    closed_sessions: (sessions?.results[0] as { n: number } | undefined)?.n ?? 0,
    results: (rows?.results ?? []) as (StudentRow & { on_time: number; late: number; absent: number; leave: number })[],
  };
}

const LABEL: Record<string, string> = { on_time: '準時', late: '遲到', absent: '未到', leave: '請假' };

/** One row per active student, one column per closed sheet (oldest first), then totals. UTF-8 BOM, formula-safe. */
export async function attendanceCsv(env: Env, courseId: string): Promise<string> {
  return toCsv(await attendanceRows(env, courseId));
}

/** Header + one row per active student (shared by the sync CSV and the export pipeline). */
export async function attendanceRows(env: Env, courseId: string): Promise<unknown[][]> {
  const [sessionsRes, studentsRes, recordsRes] = await env.DB.batch([
    env.DB.prepare(
      `SELECT id, title FROM attendance_sessions WHERE course_id = ? AND status = 'closed' AND deleted_at IS NULL ORDER BY COALESCE(opened_at, created_at), id`,
    ).bind(courseId),
    env.DB.prepare(
      `SELECT cm.user_id, u.display_name, u.email, cm.student_no, cm.seat_no FROM course_members cm JOIN users u ON u.id = cm.user_id
        WHERE cm.course_id = ? AND cm.course_role = 'student' AND cm.status = 'active' ORDER BY COALESCE(cm.seat_no, 1000000000), cm.user_id`,
    ).bind(courseId),
    env.DB.prepare(
      `SELECT ar.attendance_id, ar.user_id, ar.status, ar.leave_type FROM attendance_records ar
         JOIN attendance_sessions s ON s.id = ar.attendance_id WHERE s.course_id = ? AND s.status = 'closed' AND s.deleted_at IS NULL`,
    ).bind(courseId),
  ]);
  const sessions = (sessionsRes?.results ?? []) as { id: string; title: string }[];
  const students = (studentsRes?.results ?? []) as StudentRow[];
  const records = new Map<string, { status: string; leave_type: string | null }>();
  for (const r of (recordsRes?.results ?? []) as { attendance_id: string; user_id: string; status: string; leave_type: string | null }[])
    records.set(`${r.attendance_id}:${r.user_id}`, r);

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
