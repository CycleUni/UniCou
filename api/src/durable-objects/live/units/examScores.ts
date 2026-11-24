/**
 * Exam submission scores (M5-B06; SDD §8.3 submissions, §11.1 交卷子狀態). One statement recomputes
 * auto / manual / total score and the submitted ↔ graded status from responses.score:
 *  - auto_score   = Σ score of single / multi items (computed by the DO at accept time, T-EXAM-03/04);
 *  - manual_score = Σ score of graded text / image items, NULL while none is graded (T-EXAM-05);
 *  - total_score  = auto + manual;
 *  - status       = graded when no answered manual item is still ungraded, else submitted.
 * `in_progress` submissions (opened, never handed in) are left alone. Used by the flush verify batch (only
 * if the verify applied) and by grading (only while the activity is `closed`).
 */

const MANUAL = `('text', 'image')`;
const AUTO = `('single', 'multi')`;

const sum = (where: string) =>
  `(SELECT SUM(r.score) FROM responses r JOIN activity_items i ON i.id = r.item_id WHERE r.submission_id = submissions.id AND ${where})`;

const SET_SCORES = `
  auto_score = ROUND(COALESCE(${sum(`i.type IN ${AUTO}`)}, 0), 2),
  manual_score = ROUND(${sum(`i.type IN ${MANUAL} AND r.graded_at IS NOT NULL`)}, 2),
  total_score = ROUND(COALESCE(${sum(`i.type IN ${AUTO}`)}, 0) + COALESCE(${sum(`i.type IN ${MANUAL} AND r.graded_at IS NOT NULL`)}, 0), 2),
  status = CASE WHEN EXISTS (SELECT 1 FROM responses r JOIN activity_items i ON i.id = r.item_id
                              WHERE r.submission_id = submissions.id AND i.type IN ${MANUAL} AND r.graded_at IS NULL)
                THEN 'submitted' ELSE 'graded' END`;

/** Verify batch: every handed-in submission of the run, only if the verify statement just closed it. */
export function examScoresStmt(db: D1Database, f: { activityId: string; runNo: number; verifiedAt: number }): D1PreparedStatement {
  return db
    .prepare(
      `UPDATE submissions SET ${SET_SCORES}
        WHERE activity_id = ?1 AND run_no = ?2 AND status <> 'in_progress'
          AND EXISTS (SELECT 1 FROM activities WHERE id = ?1 AND run_no = ?2 AND status = 'closed' AND flushed_at = ?3)`,
    )
    .bind(f.activityId, f.runNo, f.verifiedAt);
}

/** Grading: the given submissions, only while the activity is still `closed`. */
export function examScoresForSubmissionsStmt(db: D1Database, activityId: string, submissionIds: readonly string[]): D1PreparedStatement {
  return db
    .prepare(
      `UPDATE submissions SET ${SET_SCORES}
        WHERE id IN (SELECT value FROM json_each(?2)) AND activity_id = ?1 AND status <> 'in_progress'
          AND EXISTS (SELECT 1 FROM activities WHERE id = ?1 AND status = 'closed' AND deleted_at IS NULL)`,
    )
    .bind(activityId, JSON.stringify(submissionIds));
}
