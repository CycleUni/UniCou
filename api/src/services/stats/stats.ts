/**
 * Grade statistics (T-GRD-01～04; D-16; feature list GRD rules), computed live from D1 — only `closed`,
 * non-deleted activities and attendance sheets count (SDD §10.6).
 *   作答率 = answered / items
 *   答對率 = correct / (answered − answered-on-keyless-items)   (NULL when the denominator is 0)
 *   出席率 = (on_time + late) / closed sheets                   (MVP: roll call only, no T-ATT-10)
 * Per-student numbers exclude anonymous activities: attributing them to a student would de-anonymise
 * the answers (D-05). Folder-level aggregates include them.
 */
import type { Env } from '../../env';
import { type Cursor, decodeCursor, type Page, toPage } from '../../lib/cursor';
import { POLICY } from '../../lib/policy';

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

/** Responses in scope; above STATS_SYNC_MAX_ROWS the caller answers 202 and computes in the background. */
export async function statsRowCount(env: Env, courseId: string): Promise<number> {
  const r = await env.DB.prepare(
    `SELECT COUNT(*) AS n FROM responses r JOIN activities a ON a.id = r.activity_id AND a.run_no = r.run_no
      WHERE a.course_id = ? AND a.status = 'closed' AND a.deleted_at IS NULL AND NOT EXISTS (SELECT 1 FROM guests g WHERE g.id = r.user_id)`,
  )
    .bind(courseId)
    .first<{ n: number }>();
  return r?.n ?? 0;
}

export const isLargeCourse = (rows: number): boolean => rows > POLICY.STATS_SYNC_MAX_ROWS;

/**
 * A group answer (T-QST-09) counts for every member of the group's D-14 snapshot, not only the sender.
 * Joined to `responses r`; individual responses (group_id NULL) match no row and keep r.user_id.
 */
export const GROUP_EXPAND = `LEFT JOIN activity_group_snapshots s
               ON r.group_id IS NOT NULL AND s.activity_id = r.activity_id AND s.run_no = r.run_no AND s.group_id = r.group_id`;

const ACTS = (folder: boolean) => `
  acts AS (SELECT id, run_no, folder_id FROM activities
            WHERE course_id = ?1 AND status = 'closed' AND deleted_at IS NULL AND kind <> 'peer' AND anonymous = 0 ${folder ? 'AND folder_id = ?2' : ''}),
  items AS (SELECT i.id FROM activity_items i JOIN acts a ON a.id = i.activity_id),
  resp AS (SELECT COALESCE(s.user_id, r.user_id) AS user_id, r.is_correct FROM responses r JOIN acts a ON a.id = r.activity_id AND a.run_no = r.run_no
             ${GROUP_EXPAND})`;

/** T-GRD-01: per student, optionally limited to one folder; cursor-paged by seat. */
export async function studentStats(
  env: Env,
  courseId: string,
  q: { folder?: string | undefined; cursor?: Cursor | undefined; limit: number },
): Promise<Page<StudentStats>> {
  const f = q.folder !== undefined;
  const key = 'COALESCE(cm.seat_no, 1000000000)';
  const { results } = await env.DB.prepare(
    `WITH ${ACTS(f)}
     SELECT cm.user_id AS id, cm.user_id, u.display_name, cm.student_no, cm.seat_no,
            (SELECT COUNT(*) FROM items) AS total_items,
            (SELECT COUNT(*) FROM resp WHERE resp.user_id = cm.user_id) AS answered,
            (SELECT COUNT(*) FROM resp WHERE resp.user_id = cm.user_id AND resp.is_correct = 1) AS correct,
            (SELECT COUNT(*) FROM resp WHERE resp.user_id = cm.user_id AND resp.is_correct IS NULL) AS keyless
       FROM course_members cm JOIN users u ON u.id = cm.user_id
      WHERE cm.course_id = ?1 AND cm.course_role = 'student' AND cm.status = 'active'
        ${q.cursor ? `AND (${key} > ?3 OR (${key} = ?3 AND cm.user_id > ?4))` : ''}
      ORDER BY ${key}, cm.user_id LIMIT ?5`,
  )
    .bind(courseId, q.folder ?? null, q.cursor?.k ?? null, q.cursor?.id ?? null, q.limit + 1)
    .all<Omit<StudentStats, 'answer_rate' | 'correct_rate'> & { id: string; keyless: number }>();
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
  const [roster, rows] = await env.DB.batch([
    env.DB.prepare(`SELECT COUNT(*) AS n FROM course_members WHERE course_id = ? AND course_role = 'student' AND status = 'active'`).bind(
      courseId,
    ),
    env.DB.prepare(
      `WITH acts AS (SELECT id, run_no, folder_id FROM activities WHERE course_id = ? AND status = 'closed' AND deleted_at IS NULL AND kind <> 'peer'),
       -- Public-play guests answer the activity but are not course members: left out of course statistics.
       resp AS (SELECT x.folder_id, r.is_correct FROM responses r JOIN acts x ON x.id = r.activity_id AND x.run_no = r.run_no
                 WHERE NOT EXISTS (SELECT 1 FROM guests g WHERE g.id = r.user_id))
       SELECT a.folder_id, f.name AS folder_name,
              COUNT(DISTINCT a.id) AS activities,
              (SELECT COUNT(*) FROM activity_items i JOIN acts x ON x.id = i.activity_id WHERE x.folder_id IS a.folder_id) AS items,
              (SELECT COUNT(*) FROM resp WHERE resp.folder_id IS a.folder_id) AS responses,
              (SELECT COUNT(*) FROM resp WHERE resp.folder_id IS a.folder_id AND resp.is_correct = 1) AS correct,
              (SELECT COUNT(*) FROM resp WHERE resp.folder_id IS a.folder_id AND resp.is_correct IS NULL) AS keyless
         FROM acts a LEFT JOIN folders f ON f.id = a.folder_id
        GROUP BY a.folder_id ORDER BY COALESCE(f.sort, 1000000000), a.folder_id`,
    ).bind(courseId),
  ]);
  const n = (roster?.results[0] as { n: number } | undefined)?.n ?? 0;
  return {
    roster_count: n,
    results: (
      (rows?.results ?? []) as {
        folder_id: string | null;
        folder_name: string | null;
        activities: number;
        items: number;
        responses: number;
        correct: number;
        keyless: number;
      }[]
    ).map((r) => ({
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
  const [sessions, att] = await env.DB.batch([
    env.DB.prepare(`SELECT COUNT(*) AS n FROM attendance_sessions WHERE course_id = ? AND status = 'closed' AND deleted_at IS NULL`).bind(
      courseId,
    ),
    env.DB.prepare(
      `SELECT ar.user_id, SUM(ar.status = 'on_time') AS on_time, SUM(ar.status = 'late') AS late, SUM(ar.status = 'absent') AS absent, SUM(ar.status = 'leave') AS leave
         FROM attendance_records ar JOIN attendance_sessions s ON s.id = ar.attendance_id
        WHERE s.course_id = ? AND s.status = 'closed' AND s.deleted_at IS NULL AND ar.user_id IN (SELECT value FROM json_each(?))
        GROUP BY ar.user_id`,
    ).bind(courseId, JSON.stringify(ids)),
  ]);
  const closed = (sessions?.results[0] as { n: number } | undefined)?.n ?? 0;
  const byUser = new Map(
    ((att?.results ?? []) as { user_id: string; on_time: number; late: number; absent: number; leave: number }[]).map((r) => [
      r.user_id,
      r,
    ]),
  );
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
 * Background computation for the 202 path (EXPORT_QUEUE consumer). Computes the exact page the request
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
