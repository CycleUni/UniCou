/**
 * Versions of an exam's published scores (SDD §22.58.5). Postgres writes them in the transaction that shows or changes the
 * scores: nothing is read into the Worker, and no published change goes without one.
 *
 * Every writer of a published score puts `lockExam` before it takes any other row (the lock order of §22.58.2, the exam first)
 * unless it already updates the exam's row, and `versionStmt` after its scores are written. The lock makes a publish and a
 * grade wait for each other, so the later statement sees the earlier one's scores and the version numbers do not collide.
 */
import { sql, type SQL } from 'drizzle-orm';
import { createDb, raw } from '../../db';
import type { Env } from '../../env';
import { uuidv7 } from '../../lib/ids';
import { inList } from '../../lib/sql';

export const lockExam = (activityId: string) => raw(sql`SELECT 1 FROM activities WHERE id = ${activityId} FOR NO KEY UPDATE`);

export interface VersionWrite {
  activityId: string;
  reason: 'published' | 'corrected';
  correctionId?: string;
  actorId: string | null;
  at: number;
  /** A grade of single papers: only those that changed, and nothing of the others. */
  submissionIds?: readonly string[];
  /** The write this belongs to applied (a condition over `a`, the exam's row). */
  guard?: SQL;
}

/**
 * A version of the papers of the run that shows its scores (closed and revealed); none when no paper differs from what the
 * versions so far say. A whole version holds every paper, one of single papers only those that changed. The first of a run
 * is always whole.
 */
export function versionStmt(w: VersionWrite) {
  const id = uuidv7();
  const some = w.submissionIds;
  return raw(sql`
    WITH act AS (
      SELECT a.id, a.course_id, a.run_no FROM activities a
       WHERE a.id = ${w.activityId} AND a.kind = 'exam' AND a.status = 'closed' AND a.revealed = 1 AND a.deleted_at IS NULL
         ${w.guard === undefined ? sql`` : sql`AND ${w.guard}`}
    ), prior AS (
      SELECT DISTINCT ON (r.submission_id) r.submission_id, r.total, r.items
        FROM score_version_rows r JOIN score_versions v ON v.id = r.version_id JOIN act ON act.id = v.activity_id AND act.run_no = v.run_no
       ORDER BY r.submission_id, v.version_no DESC
    ), cur AS (
      SELECT s.id AS submission_id, s.user_id, s.total_score AS total,
             (SELECT COALESCE(jsonb_object_agg(x.item_id, x.score), '{}'::jsonb)::text FROM (
                SELECT r.item_id, r.score FROM responses r WHERE r.submission_id = s.id
                UNION ALL
                SELECT fc.id, fc.points FROM activity_items fc
                 WHERE fc.activity_id = s.activity_id AND fc.full_credit_run = s.run_no
                   AND (fc.draw_group IS NULL OR fc.id IN (SELECT json_array_elements_text(s.assigned_json::json)))
                   AND NOT EXISTS (SELECT 1 FROM responses fr WHERE fr.submission_id = s.id AND fr.item_id = fc.id)
             ) x) AS items
        FROM submissions s JOIN act ON s.activity_id = act.id AND s.run_no = act.run_no
       WHERE s.status <> 'in_progress'
         ${some === undefined ? sql`` : sql`AND (${inList(sql.raw('s.id'), some)} OR NOT EXISTS (SELECT 1 FROM prior))`}
    ), changed AS (
      SELECT cur.submission_id FROM cur LEFT JOIN prior p ON p.submission_id = cur.submission_id
       WHERE p.submission_id IS NULL OR p.total IS DISTINCT FROM cur.total OR p.items <> cur.items
    ), kept AS (
      SELECT * FROM cur
       WHERE EXISTS (SELECT 1 FROM changed)
         ${some === undefined ? sql`` : sql`AND (cur.submission_id IN (SELECT submission_id FROM changed) OR NOT EXISTS (SELECT 1 FROM prior))`}
    ), made AS (
      INSERT INTO score_versions (id, course_id, activity_id, run_no, version_no, reason, correction_id, actor_id, hash, created_at)
      SELECT ${id}, act.course_id, act.id, act.run_no,
             1 + COALESCE((SELECT MAX(v.version_no) FROM score_versions v WHERE v.activity_id = act.id AND v.run_no = act.run_no), 0),
             ${w.reason}, ${w.correctionId ?? null}, ${w.actorId},
             (SELECT encode(sha256(convert_to(string_agg(
                       k.submission_id || E'\\t' || COALESCE(k.total::text, '') || E'\\t' || k.items, E'\\n' ORDER BY k.submission_id), 'UTF8')), 'hex')
                FROM kept k),
             ${w.at}
        FROM act WHERE EXISTS (SELECT 1 FROM kept)
      RETURNING id
    )
    INSERT INTO score_version_rows (version_id, submission_id, user_id, total, items)
    SELECT made.id, k.submission_id, k.user_id, k.total, k.items FROM made, kept k`);
}

/**
 * The run's versions, newest first, each with how many papers differ from what stood before it (staff); null for the run's
 * first, which has nothing before it (an exam published before migration 0044 starts with a `corrected` one).
 */
export async function listVersions(env: Env, activityId: string) {
  const rows = await createDb(env.UNICOU_DB).execute<{
    version_no: number;
    reason: 'published' | 'corrected';
    correction_id: string | null;
    actor_name: string | null;
    created_at: number;
    hash: string;
    changed: number | null;
  }>(sql`
    WITH v AS (
      SELECT v.* FROM score_versions v JOIN activities a ON a.id = v.activity_id AND a.run_no = v.run_no WHERE v.activity_id = ${activityId}
    ), x AS (
      SELECT r.version_id, r.total, r.items,
             LAG(r.total) OVER w AS total_before, LAG(r.items) OVER w AS items_before
        FROM score_version_rows r JOIN v ON v.id = r.version_id
      WINDOW w AS (PARTITION BY r.submission_id ORDER BY v.version_no)
    )
    SELECT v.version_no::int AS version_no, v.reason, v.correction_id, u.display_name AS actor_name, v.created_at::float8 AS created_at, v.hash,
           CASE WHEN v.version_no > 1 THEN (SELECT COUNT(*) FROM x WHERE x.version_id = v.id
              AND (x.items_before IS NULL OR x.total IS DISTINCT FROM x.total_before OR x.items <> x.items_before))::int END AS changed
      FROM v LEFT JOIN users u ON u.id = v.actor_id
     ORDER BY v.version_no DESC`);
  return [...rows];
}

export async function hasVersion(env: Env, activityId: string, versionNo: number): Promise<boolean> {
  return (await listVersions(env, activityId)).some((v) => v.version_no === versionNo);
}

/** Every paper of the run as it stood at version `versionNo`, by seat. */
export async function versionPapers(env: Env, courseId: string, activityId: string, versionNo: number) {
  const rows = await createDb(env.UNICOU_DB).execute<{
    seat_no: number | null;
    student_no: string | null;
    display_name: string | null;
    total: number | null;
    items: string;
  }>(sql`
    SELECT m.seat_no::int AS seat_no, m.student_no, u.display_name, p.total, p.items
      FROM (SELECT DISTINCT ON (r.submission_id) r.submission_id, r.user_id, r.total, r.items
              FROM score_version_rows r
              JOIN score_versions v ON v.id = r.version_id
              JOIN activities a ON a.id = v.activity_id AND a.run_no = v.run_no
             WHERE v.activity_id = ${activityId} AND v.course_id = ${courseId} AND v.version_no <= ${versionNo}
             ORDER BY r.submission_id, v.version_no DESC) p
      LEFT JOIN users u ON u.id = p.user_id
      LEFT JOIN course_members m ON m.course_id = ${courseId} AND m.user_id = p.user_id
     ORDER BY COALESCE(m.seat_no, 1000000000), p.user_id`);
  return [...rows].map((r) => ({ ...r, items: JSON.parse(r.items) as Record<string, number | null> }));
}
