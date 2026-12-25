/**
 * Exam drafts in CourseLive DO storage (SDD §22.70): the latest answers a student's App saved while the paper
 * was open, one row per (exam, run, student). A draft is private working state, never a response: no reader
 * (staff views, stats, projector, flush) looks at this table. It becomes a submission only when the exam seals, or the
 * student's own time ends (SDD §22.94), and the student never handed in (CourseLive.settleExamDrafts, collectDue), and is
 * dropped with the unit's data.
 */
export const EXAM_DRAFT_SCHEMA = `
CREATE TABLE IF NOT EXISTS live_exam_drafts (
  activity_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  user_id TEXT NOT NULL,
  answers_json TEXT NOT NULL,
  seq INTEGER NOT NULL,
  saved_at INTEGER NOT NULL,
  PRIMARY KEY (activity_id, run_no, user_id)
) WITHOUT ROWID;
`;

export type ExamDraftRow = {
  activity_id: string;
  run_no: number;
  user_id: string;
  /** JSON `{ itemId, answerJson }[]`: answers already validated by acceptAnswer when saved. */
  answers_json: string;
  /** The App's own monotonic counter: a late, reordered request never replaces a newer draft. */
  seq: number;
  saved_at: number;
};

export type StoredDraftAnswer = { itemId: string; answerJson: string };

export function getDraft(sql: SqlStorage, activityId: string, runNo: number, userId: string): ExamDraftRow | null {
  return (
    sql
      .exec<ExamDraftRow>(`SELECT * FROM live_exam_drafts WHERE activity_id = ? AND run_no = ? AND user_id = ?`, activityId, runNo, userId)
      .toArray()[0] ?? null
  );
}

/**
 * Replaces the draft and returns the row now held. Without `base` a stored higher `seq` wins. With it the draft must be
 * the one the device builds on, else nothing is stored and it is `stale`; what is stored always gets a higher `seq`. Two
 * devices can choose the same number, so only the same answers are a retry.
 */
export function putDraft(sql: SqlStorage, sent: ExamDraftRow, base?: number | null): { row: ExamDraftRow; stale: boolean } {
  let row = sent;
  const held = getDraft(sql, row.activity_id, row.run_no, row.user_id);
  if (held !== null && base === undefined && held.seq > row.seq) return { row: held, stale: false };
  if (held !== null && base !== undefined) {
    if (held.seq === row.seq && held.answers_json === row.answers_json) return { row: held, stale: false };
    if (held.seq !== base) return { row: held, stale: true };
    row = { ...row, seq: Math.max(held.seq + 1, row.seq) };
  }
  sql.exec(
    `INSERT INTO live_exam_drafts (activity_id, run_no, user_id, answers_json, seq, saved_at) VALUES (?, ?, ?, ?, ?, ?)
     ON CONFLICT (activity_id, run_no, user_id) DO UPDATE SET answers_json = excluded.answers_json, seq = excluded.seq, saved_at = excluded.saved_at`,
    row.activity_id,
    row.run_no,
    row.user_id,
    row.answers_json,
    row.seq,
    row.saved_at,
  );
  return { row, stale: false };
}

export function draftsOf(sql: SqlStorage, activityId: string, runNo: number): ExamDraftRow[] {
  return sql.exec<ExamDraftRow>(`SELECT * FROM live_exam_drafts WHERE activity_id = ? AND run_no = ?`, activityId, runNo).toArray();
}

export function deleteDrafts(sql: SqlStorage, activityId: string): void {
  sql.exec(`DELETE FROM live_exam_drafts WHERE activity_id = ?`, activityId);
}

/** One student's draft only: their paper was collected at their own deadline (SDD §22.94). */
export function deleteDraft(sql: SqlStorage, activityId: string, runNo: number, userId: string): void {
  sql.exec(`DELETE FROM live_exam_drafts WHERE activity_id = ? AND run_no = ? AND user_id = ?`, activityId, runNo, userId);
}

/** Who has a draft and has not handed in, with when they opened their paper (without the answers). */
export function draftClocks(sql: SqlStorage, activityId: string, runNo: number): { user_id: string; started_at: number | null }[] {
  return sql
    .exec<{ user_id: string; started_at: number | null }>(
      `SELECT d.user_id AS user_id, s.started_at AS started_at FROM live_exam_drafts d
         JOIN live_submissions s ON s.activity_id = d.activity_id AND s.run_no = d.run_no AND s.respondent_key = 'u:' || d.user_id
        WHERE d.activity_id = ? AND d.run_no = ? AND s.status = 'in_progress'`,
      activityId,
      runNo,
    )
    .toArray();
}
