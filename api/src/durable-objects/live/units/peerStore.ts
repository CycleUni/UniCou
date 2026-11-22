/**
 * Peer review rows in CourseLive DO storage (M5-B07; SDD §10.3). Like answers, reviews live only here
 * while the activity is open and are flushed to D1 when it settles; presenting-group switches
 * (T-PEER-03) are recorded here too and flushed with them.
 */

export const PEER_SCHEMA = `
CREATE TABLE IF NOT EXISTS live_peer_reviews (
  activity_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  reviewer_id TEXT NOT NULL,
  target_key TEXT NOT NULL,
  criterion_id TEXT NOT NULL,
  id TEXT NOT NULL,
  lseq INTEGER NOT NULL,
  target_group_id TEXT,
  target_user_id TEXT,
  score INTEGER,
  comment TEXT,
  submitted_at INTEGER NOT NULL,
  rev INTEGER NOT NULL,
  PRIMARY KEY (activity_id, run_no, reviewer_id, target_key, criterion_id)
);
CREATE INDEX IF NOT EXISTS ix_lpr_lseq ON live_peer_reviews (activity_id, lseq);
CREATE TABLE IF NOT EXISTS live_peer_targets (
  activity_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  group_id TEXT NOT NULL,
  opened_at INTEGER NOT NULL,
  closed_at INTEGER,
  lseq INTEGER NOT NULL,
  PRIMARY KEY (activity_id, group_id, opened_at)
);
CREATE INDEX IF NOT EXISTS ix_lpt_lseq ON live_peer_targets (activity_id, lseq);
`;

export type PeerReviewRow = {
  activity_id: string;
  run_no: number;
  reviewer_id: string;
  /** `g:<group>` (inter) or `u:<user>` (intra). */
  target_key: string;
  criterion_id: string;
  id: string;
  lseq: number;
  target_group_id: string | null;
  target_user_id: string | null;
  score: number | null;
  comment: string | null;
  submitted_at: number;
  rev: number;
};

export type PeerTargetRow = {
  activity_id: string;
  run_no: number;
  group_id: string;
  opened_at: number;
  closed_at: number | null;
  lseq: number;
};

export const targetKeyOf = (t: { target_group_id: string | null; target_user_id: string | null }) =>
  t.target_group_id !== null ? `g:${t.target_group_id}` : `u:${t.target_user_id ?? ''}`;

export function deletePeerData(sql: SqlStorage, activityId: string): void {
  sql.exec(`DELETE FROM live_peer_reviews WHERE activity_id = ?`, activityId);
  sql.exec(`DELETE FROM live_peer_targets WHERE activity_id = ?`, activityId);
}

function upsert(sql: SqlStorage, table: string, r: Record<string, SqlStorageValue>, key: string[]): void {
  const keys = Object.keys(r);
  sql.exec(
    `INSERT INTO ${table} (${keys.join(', ')}) VALUES (${keys.map(() => '?').join(', ')})
     ON CONFLICT (${key.join(', ')}) DO UPDATE SET ${keys
       .filter((k) => !key.includes(k))
       .map((k) => `${k} = excluded.${k}`)
       .join(', ')}`,
    ...keys.map((k) => r[k] ?? null),
  );
}

export class PeerStore {
  constructor(private readonly sql: SqlStorage) {}

  reviews(activityId: string, runNo: number): PeerReviewRow[] {
    return this.sql
      .exec<PeerReviewRow>(
        `SELECT * FROM live_peer_reviews WHERE activity_id = ? AND run_no = ? ORDER BY submitted_at, id`,
        activityId,
        runNo,
      )
      .toArray();
  }

  /** One reviewer's rows for one target (one per criterion). */
  reviewsFor(activityId: string, runNo: number, reviewerId: string, targetKey: string): PeerReviewRow[] {
    return this.sql
      .exec<PeerReviewRow>(
        `SELECT * FROM live_peer_reviews WHERE activity_id = ? AND run_no = ? AND reviewer_id = ? AND target_key = ?`,
        activityId,
        runNo,
        reviewerId,
        targetKey,
      )
      .toArray();
  }

  /** Targets a reviewer has already rated (keys only: S-PEER-02 students never read scores back). */
  reviewedKeys(activityId: string, runNo: number, reviewerId: string): string[] {
    return this.sql
      .exec<{ k: string }>(
        `SELECT DISTINCT target_key AS k FROM live_peer_reviews WHERE activity_id = ? AND run_no = ? AND reviewer_id = ? ORDER BY k`,
        activityId,
        runNo,
        reviewerId,
      )
      .toArray()
      .map((r) => r.k);
  }

  upsertReview(r: PeerReviewRow): void {
    upsert(this.sql, 'live_peer_reviews', r, ['activity_id', 'run_no', 'reviewer_id', 'target_key', 'criterion_id']);
  }

  reviewsAfter(activityId: string, cursor: number, limit: number): PeerReviewRow[] {
    return this.sql
      .exec<PeerReviewRow>(
        `SELECT * FROM live_peer_reviews WHERE activity_id = ? AND lseq > ? ORDER BY lseq LIMIT ?`,
        activityId,
        cursor,
        limit,
      )
      .toArray();
  }

  openTargets(activityId: string): PeerTargetRow[] {
    return this.sql
      .exec<PeerTargetRow>(
        `SELECT * FROM live_peer_targets WHERE activity_id = ? AND closed_at IS NULL ORDER BY opened_at, group_id`,
        activityId,
      )
      .toArray();
  }

  upsertTarget(r: PeerTargetRow): void {
    upsert(this.sql, 'live_peer_targets', r, ['activity_id', 'group_id', 'opened_at']);
  }

  targetsAfter(activityId: string, cursor: number, limit: number): PeerTargetRow[] {
    return this.sql
      .exec<PeerTargetRow>(
        `SELECT * FROM live_peer_targets WHERE activity_id = ? AND lseq > ? ORDER BY lseq LIMIT ?`,
        activityId,
        cursor,
        limit,
      )
      .toArray();
  }

  /** Seal values: review rows, their rev sum, distinct reviewers. */
  totals(activityId: string): { count: number; revSum: number; subCount: number } {
    const r = this.sql
      .exec<{ n: number; s: number; r: number }>(
        `SELECT COUNT(*) AS n, COALESCE(SUM(rev), 0) AS s, COUNT(DISTINCT reviewer_id) AS r FROM live_peer_reviews WHERE activity_id = ?`,
        activityId,
      )
      .one();
    return { count: r.n, revSum: r.s, subCount: r.r };
  }
}
