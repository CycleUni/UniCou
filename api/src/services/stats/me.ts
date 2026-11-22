/**
 * A student's own history (S-ATT-03, S-GRD-01; T-CRS-08 / D-19 gate enforced by the route).
 * Same rules as the staff statistics (stats.ts): only `closed`, non-deleted activities and sheets count;
 * anonymous activities are excluded from per-student numbers (D-05); GPS coordinates are never returned.
 */
import type { Env } from '../../env';
import { GROUP_EXPAND } from './stats';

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
  const { results } = await env.DB.prepare(
    `SELECT s.id, s.title, s.mode, s.opened_at, s.closed_at, ar.status, ar.leave_type, ar.checked_in_at
       FROM attendance_sessions s
       LEFT JOIN attendance_records ar ON ar.attendance_id = s.id AND ar.user_id = ?2
      WHERE s.course_id = ?1 AND s.status = 'closed' AND s.deleted_at IS NULL
      ORDER BY COALESCE(s.opened_at, s.created_at) DESC, s.id DESC`,
  )
    .bind(courseId, userId)
    .all<AttendanceRow>();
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

/** S-GRD-01: own answering and attendance rates, overall and per folder. */
export async function myStats(env: Env, courseId: string, userId: string) {
  const [byFolder, att] = await env.DB.batch([
    env.DB.prepare(
      `WITH acts AS (SELECT id, run_no, folder_id FROM activities
                      WHERE course_id = ?1 AND status = 'closed' AND deleted_at IS NULL AND kind <> 'peer' AND anonymous = 0),
            items AS (SELECT a.folder_id, COUNT(*) AS n FROM activity_items i JOIN acts a ON a.id = i.activity_id GROUP BY a.folder_id),
            resp AS (SELECT a.folder_id, COUNT(*) AS answered, SUM(r.is_correct = 1) AS correct, SUM(r.is_correct IS NULL) AS keyless
                       FROM responses r JOIN acts a ON a.id = r.activity_id AND a.run_no = r.run_no
                            ${GROUP_EXPAND}
                      WHERE COALESCE(s.user_id, r.user_id) = ?2 GROUP BY a.folder_id)
       SELECT items.folder_id, f.name AS folder_name, items.n AS total_items,
              COALESCE(resp.answered, 0) AS answered, COALESCE(resp.correct, 0) AS correct, COALESCE(resp.keyless, 0) AS keyless
         FROM items LEFT JOIN resp ON resp.folder_id IS items.folder_id LEFT JOIN folders f ON f.id = items.folder_id
        ORDER BY COALESCE(f.sort, 1000000000), items.folder_id`,
    ).bind(courseId, userId),
    env.DB.prepare(
      `SELECT COUNT(*) AS closed_sessions,
              COALESCE(SUM(ar.status = 'on_time'), 0) AS on_time, COALESCE(SUM(ar.status = 'late'), 0) AS late,
              COALESCE(SUM(ar.status = 'absent'), 0) AS absent, COALESCE(SUM(ar.status = 'leave'), 0) AS leave
         FROM attendance_sessions s LEFT JOIN attendance_records ar ON ar.attendance_id = s.id AND ar.user_id = ?2
        WHERE s.course_id = ?1 AND s.status = 'closed' AND s.deleted_at IS NULL`,
    ).bind(courseId, userId),
  ]);
  const folders = (byFolder?.results ?? []) as {
    folder_id: string | null;
    folder_name: string | null;
    total_items: number;
    answered: number;
    correct: number;
    keyless: number;
  }[];
  const sum = folders.reduce(
    (acc, f) => ({
      total_items: acc.total_items + f.total_items,
      answered: acc.answered + f.answered,
      correct: acc.correct + f.correct,
      keyless: acc.keyless + f.keyless,
    }),
    { total_items: 0, answered: 0, correct: 0, keyless: 0 },
  );
  const a = ((att?.results ?? [])[0] ?? { closed_sessions: 0, on_time: 0, late: 0, absent: 0, leave: 0 }) as {
    closed_sessions: number;
    on_time: number;
    late: number;
    absent: number;
    leave: number;
  };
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
    folders: folders.map((f) => ({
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
