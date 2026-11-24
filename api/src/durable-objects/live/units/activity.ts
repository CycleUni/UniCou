/**
 * Activity unit ↔ D1 (SDD §10.3.4–§10.3.7). Steps: submissions → responses (FK order) → verify.
 * Reopening a closed run hydrates D1 rows back into the DO with their ids and revs, so unchanged
 * answers flush as no-ops and keep their manual grades; changed answers carry a higher rev and clear them.
 */
import type { AnswerRow, Store, SubmissionRow, UnitRow } from '../store';
import type { FlushRow, UnitAdapter } from './adapter';
import type { PeerConfig } from './peer';
import type { ExamSettings } from '../policies/exam';
import { examScoresStmt } from './examScores';

/** One snapshotted default group (D-14): who may answer for `g:<id>`. */
export interface LiveGroup {
  id: string;
  name: string;
  user_ids: string[];
}

export interface ActivityConfig {
  course_id: string;
  title: string;
  kind: 'question' | 'quick' | 'set' | 'peer' | 'exam';
  /** M5-B07: mode and criteria of a `peer` activity (its `groups` are the run's snapshot, D-14). */
  peer?: PeerConfig;
  /** M5-B06: scored exams (T-EXAM-02/04); absent for other kinds. */
  exam?: ExamSettings;
  /** T-QST-09. Optional so configs stored before M5-B04 still parse (absent = individual). */
  answer_mode?: 'individual' | 'group';
  /** Group snapshot of this run (answer_mode = group, and every `peer` activity). */
  groups?: LiveGroup[];
  anonymous: boolean;
  allow_revise: boolean;
  revealed: boolean;
  show_names: boolean;
  duration_sec: number | null;
  class_session_id: string | null;
  roster_count: number;
  items: {
    id: string;
    type: 'single' | 'multi' | 'text' | 'image';
    prompt: string;
    max_chars: number;
    /** T-QST-08 (implied by type `image`). */
    require_image?: boolean;
    /** T-QST-10. */
    media_file_id?: string | null;
    /** M5-B06: exam points (decimals allowed); null/absent outside exams. */
    points?: number | null;
    options: { id: string; label: string; is_correct: boolean; media_file_id?: string | null }[];
  }[];
}

export function activityOpenStmts(
  db: D1Database,
  f: {
    id: string;
    runNo: number;
    t: number;
    endsAt: number | null;
    hardCloseAt: number;
    classSessionId: string | null;
    folderId: string | null;
    allowRevise: boolean;
    durationSec: number | null;
    reopen: boolean;
    courseId: string;
    /** Group snapshot to persist on a first play of this run (D-14); a re-open keeps the stored one. */
    groups?: readonly LiveGroup[] | undefined;
  },
): D1PreparedStatement[] {
  const snapshot = (f.groups ?? []).flatMap((g) => g.user_ids.map((u) => ({ g: g.id, n: g.name, u })));
  return [
    db
      .prepare(
        `UPDATE activities SET status = 'open', opened_at = ?1, ends_at = ?2, hard_close_at = ?3, closed_at = NULL, flushed_at = NULL, close_reason = NULL,
                response_count = NULL, submission_count = NULL, class_session_id = COALESCE(?4, class_session_id), folder_id = COALESCE(folder_id, ?5),
                allow_revise = ?6, duration_sec = ?7, status_changed_at = ?1, updated_at = ?1
          WHERE id = ?8 AND run_no = ?9 AND deleted_at IS NULL AND status IN (${f.reopen ? "'closed'" : "'ready'"})`,
      )
      .bind(f.t, f.endsAt, f.hardCloseAt, f.classSessionId, f.folderId, Number(f.allowRevise), f.durationSec, f.id, f.runNo),
    // D-14: the group snapshot lands in the same transaction as the open, and only if the open applied.
    ...(!f.reopen && snapshot.length > 0
      ? [
          db
            .prepare(
              `INSERT OR IGNORE INTO activity_group_snapshots (activity_id, run_no, group_id, group_name, user_id)
               SELECT ?1, ?2, json_extract(j.value, '$.g'), json_extract(j.value, '$.n'), json_extract(j.value, '$.u') FROM json_each(?3) AS j
                WHERE EXISTS (SELECT 1 FROM activities WHERE id = ?1 AND run_no = ?2 AND status = 'open' AND status_changed_at = ?4)`,
            )
            .bind(f.id, f.runNo, JSON.stringify(snapshot), f.t),
        ]
      : []),
    // Re-opening changes what the course statistics may include (SDD §10.3.7).
    ...(f.reopen
      ? [
          db
            .prepare(
              `UPDATE courses SET stats_rev = stats_rev + 1 WHERE id = ? AND EXISTS (SELECT 1 FROM activities WHERE id = ? AND status = 'open' AND status_changed_at = ?)`,
            )
            .bind(f.courseId, f.id, f.t),
        ]
      : []),
  ];
}

export function statusStmt(
  db: D1Database,
  id: string,
  target: string,
  allowedFrom: string[],
  fields: Record<string, unknown>,
  now: number,
): D1PreparedStatement {
  const extra = Object.keys(fields).filter((k) => ['close_reason', 'closed_at'].includes(k));
  return db
    .prepare(
      `UPDATE activities SET status = ?, status_changed_at = ?${extra.map((k) => `, ${k} = ?`).join('')} WHERE id = ? AND status IN (SELECT value FROM json_each(?))`,
    )
    .bind(target, now, ...extra.map((k) => fields[k] ?? null), id, JSON.stringify(allowedFrom));
}

export async function d1Status(db: D1Database, id: string): Promise<{ status: string; flushed_at: number | null } | null> {
  return db.prepare(`SELECT status, flushed_at FROM activities WHERE id = ?`).bind(id).first();
}

function submissionsStmt(db: D1Database, unit: UnitRow, rows: readonly SubmissionRow[]): D1PreparedStatement {
  return db
    .prepare(
      `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, group_id, status, started_at, submitted_at, rev, order_seed)
       SELECT json_extract(j.value, '$.id'), ?1, ?2, json_extract(j.value, '$.rk'), json_extract(j.value, '$.uid'), json_extract(j.value, '$.gid'),
              json_extract(j.value, '$.st'), json_extract(j.value, '$.start'), json_extract(j.value, '$.at'), json_extract(j.value, '$.rev'),
              json_extract(j.value, '$.seed')
         FROM json_each(?3) AS j WHERE true
       ON CONFLICT (activity_id, run_no, respondent_key) DO UPDATE SET
         user_id = excluded.user_id, group_id = excluded.group_id, status = excluded.status, submitted_at = excluded.submitted_at, rev = excluded.rev,
         order_seed = COALESCE(submissions.order_seed, excluded.order_seed)
       WHERE excluded.rev > submissions.rev`,
    )
    .bind(
      unit.unit_id,
      unit.run_no,
      JSON.stringify(
        rows.map((r) => ({
          id: r.id,
          rk: r.respondent_key,
          uid: r.user_id,
          gid: r.group_id,
          st: r.status,
          start: r.started_at,
          at: r.submitted_at,
          rev: r.rev,
          seed: r.order_seed ?? null,
        })),
      ),
    );
}

function responsesStmt(db: D1Database, unit: UnitRow, rows: readonly AnswerRow[]): D1PreparedStatement {
  return db
    .prepare(
      `INSERT INTO responses (id, submission_id, activity_id, item_id, run_no, respondent_key, user_id, group_id, answer_json, is_correct, submitted_at, rev, score)
       SELECT json_extract(j.value, '$.id'), json_extract(j.value, '$.sid'), ?1, json_extract(j.value, '$.item'), ?2, json_extract(j.value, '$.rk'),
              json_extract(j.value, '$.uid'), json_extract(j.value, '$.gid'), json_extract(j.value, '$.ans'), json_extract(j.value, '$.ok'),
              json_extract(j.value, '$.at'), json_extract(j.value, '$.rev'), json_extract(j.value, '$.sc')
         FROM json_each(?3) AS j WHERE true
       ON CONFLICT (item_id, run_no, respondent_key) DO UPDATE SET
         answer_json = excluded.answer_json, is_correct = excluded.is_correct, submitted_at = excluded.submitted_at, rev = excluded.rev,
         -- A changed answer voids the manual grade; exam choice items carry their new automatic score (M5-B06).
         user_id = excluded.user_id, group_id = excluded.group_id, score = excluded.score, graded_by = NULL, graded_at = NULL
       WHERE excluded.rev > responses.rev`,
    )
    .bind(
      unit.unit_id,
      unit.run_no,
      JSON.stringify(
        rows.map((r) => ({
          id: r.id,
          sid: r.submission_id,
          item: r.item_id,
          rk: r.respondent_key,
          uid: r.user_id,
          gid: r.group_id,
          ans: r.answer_json,
          ok: r.is_correct,
          at: r.submitted_at,
          rev: r.rev,
          sc: r.score ?? null,
        })),
      ),
    );
}

export function verifyStmts(db: D1Database, unit: UnitRow, courseId: string, now: number): D1PreparedStatement[] {
  const c = JSON.parse(unit.config_json) as ActivityConfig;
  return [
    db
      .prepare(
        `UPDATE activities SET status = 'closed', closed_at = ?1, flushed_at = ?2, status_changed_at = ?2, response_count = ?3, submission_count = ?4,
                close_reason = COALESCE(close_reason, ?5), revealed = ?6, allow_revise = ?7, show_names = ?8, ends_at = ?9
          WHERE id = ?10 AND run_no = ?11 AND status IN ('closing', 'flushing', 'flush_failed')
            AND (SELECT COUNT(*) FROM responses WHERE activity_id = ?10 AND run_no = ?11) = ?3
            AND (SELECT COALESCE(SUM(rev), 0) FROM responses WHERE activity_id = ?10 AND run_no = ?11) = ?12
            AND (SELECT COUNT(*) FROM submissions WHERE activity_id = ?10 AND run_no = ?11) = ?4`,
      )
      .bind(
        unit.effective_end_at,
        now,
        unit.sealed_count,
        unit.sealed_sub_count,
        unit.close_reason,
        Number(c.revealed),
        Number(c.allow_revise),
        Number(c.show_names),
        unit.ends_at,
        unit.unit_id,
        unit.run_no,
        unit.sealed_rev_sum,
      ),
    db
      .prepare(
        `UPDATE courses SET stats_rev = stats_rev + 1 WHERE id = ? AND EXISTS (SELECT 1 FROM activities WHERE id = ? AND status = 'closed' AND flushed_at = ?)`,
      )
      .bind(courseId, unit.unit_id, now),
    // M5-B06: exam submission scores, in the same transaction and only if the verify applied.
    ...(c.kind === 'exam' ? [examScoresStmt(db, { activityId: unit.unit_id, runNo: unit.run_no, verifiedAt: now })] : []),
  ];
}

export const activityAdapter: UnitAdapter = {
  steps: ['submissions', 'responses'],
  events: 'activity',
  rows: (store: Store, unit: UnitRow, step: string, cursor: number, limit: number) =>
    step === 'submissions' ? store.submissionsAfter(unit.unit_id, cursor, limit) : store.answersAfter(unit.unit_id, cursor, limit),
  chunkStmt: (db, unit, step, rows: readonly FlushRow[]) =>
    step === 'submissions'
      ? submissionsStmt(db, unit, rows as readonly SubmissionRow[])
      : responsesStmt(db, unit, rows as readonly AnswerRow[]),
  totals: (store, unit) => store.activityTotals(unit.unit_id),
  verifyStmts,
  statusStmt,
  d1Status,
  settledData: (unit) => ({ activity_id: unit.unit_id, run_no: unit.run_no, response_count: unit.sealed_count ?? 0 }),
};

/**
 * Hydration source for a re-open: the run's D1 rows, paged by id. Scores stay in D1: an unchanged answer
 * flushes as a no-op (keeping its score and manual grade), a changed one carries the DO's new score.
 */
export async function hydrateRows(
  db: D1Database,
  activityId: string,
  runNo: number,
): Promise<{ subs: Omit<SubmissionRow, 'lseq'>[]; answers: Omit<AnswerRow, 'lseq'>[] }> {
  const subs: Omit<SubmissionRow, 'lseq'>[] = [];
  const answers: Omit<AnswerRow, 'lseq'>[] = [];
  for (let after = ''; ;) {
    const { results } = await db
      .prepare(
        `SELECT id, activity_id, run_no, respondent_key, user_id, group_id, status, started_at, submitted_at, rev, order_seed FROM submissions WHERE activity_id = ? AND run_no = ? AND id > ? ORDER BY id LIMIT 500`,
      )
      .bind(activityId, runNo, after)
      .all<Omit<SubmissionRow, 'lseq'>>();
    subs.push(...results);
    if (results.length < 500) break;
    after = results.at(-1)?.id ?? '';
  }
  for (let after = ''; ;) {
    const { results } = await db
      .prepare(
        `SELECT item_id, run_no, respondent_key, activity_id, id, submission_id, user_id, group_id, answer_json, is_correct, submitted_at, rev FROM responses WHERE activity_id = ? AND run_no = ? AND id > ? ORDER BY id LIMIT 500`,
      )
      .bind(activityId, runNo, after)
      .all<Omit<AnswerRow, 'lseq'>>();
    answers.push(...results);
    if (results.length < 500) break;
    after = results.at(-1)?.id ?? '';
  }
  return { subs, answers };
}
