/**
 * Exam drafts in CourseLive DO storage (SDD §22.70): the latest answers a student's App saved while the paper
 * was open, one row per (exam, run, student). A draft is private working state, never a response: no reader
 * (staff views, stats, projector, flush) looks at this table. It becomes a submission only when the exam seals
 * and the student never handed in (CourseLive.settleExamDrafts), and is dropped with the unit's data.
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
);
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

/** Replaces the draft unless the stored one carries a higher `seq`. Returns the row now held. */
export function putDraft(sql: SqlStorage, row: ExamDraftRow): ExamDraftRow {
  const held = getDraft(sql, row.activity_id, row.run_no, row.user_id);
  if (held !== null && held.seq > row.seq) return held;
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
  return row;
}

export function draftsOf(sql: SqlStorage, activityId: string, runNo: number): ExamDraftRow[] {
  return sql.exec<ExamDraftRow>(`SELECT * FROM live_exam_drafts WHERE activity_id = ? AND run_no = ?`, activityId, runNo).toArray();
}

export function deleteDrafts(sql: SqlStorage, activityId: string): void {
  sql.exec(`DELETE FROM live_exam_drafts WHERE activity_id = ?`, activityId);
}
