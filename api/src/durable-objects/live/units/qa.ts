/**
 * Anonymous Q&A wall (T-INT-05/06, S-INT-03/04; D-05, D-22; SDD §22.21). While the teacher has the wall on,
 * students post short questions and upvote others' (once each); everyone sees the list sorted by votes or time.
 * Staff mark questions answered, pin them, or hide abusive ones; hidden questions disappear for students.
 *
 * Anonymity follows D-05: the author's and voters' user ids are kept here for the per-student limits and abuse
 * handling, and never leave this object — no API, event or export carries them (a student only learns which
 * questions are their own, and which they upvoted).
 *
 * Storage is this object only. Nothing is written to D1: the wall belongs to the class. Switching it off stops
 * new questions and votes but keeps the list on screen; clearing it, the class ending, the course closing or
 * LIVE_IDLE_CLOSE without any activity deletes everything (SDD §22.21).
 */
import { POLICY } from '../../../lib/policy';

export const QA_SCHEMA = `
CREATE TABLE IF NOT EXISTS live_qa_question (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  text TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  votes INTEGER NOT NULL DEFAULT 0,
  answered INTEGER NOT NULL DEFAULT 0,
  pinned INTEGER NOT NULL DEFAULT 0,
  hidden INTEGER NOT NULL DEFAULT 0,
  dirty INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS ix_lqq_user ON live_qa_question (user_id, created_at);
CREATE TABLE IF NOT EXISTS live_qa_vote (
  question_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  PRIMARY KEY (question_id, user_id)
);
CREATE TABLE IF NOT EXISTS live_qa_state (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  open INTEGER NOT NULL,
  opened_at INTEGER NOT NULL,
  touched_at INTEGER NOT NULL,
  due_at INTEGER
);
`;

/** A question as anyone may see it: never the author. */
export interface QaQuestion {
  id: string;
  text: string;
  created_at: number;
  votes: number;
  answered: boolean;
  pinned: boolean;
  /** Staff view only (students never receive hidden questions). */
  hidden?: boolean;
  /** Student view only: posted by the viewer. */
  mine?: boolean;
  /** Student view only: the viewer has upvoted it. */
  voted?: boolean;
}

/** Snapshot `qa` and the switch / clear responses. */
export interface QaView {
  open: boolean;
  opened_at: number | null;
  questions: QaQuestion[];
}

type QuestionRow = {
  id: string;
  user_id: string;
  text: string;
  created_at: number;
  votes: number;
  answered: number;
  pinned: number;
  hidden: number;
};

/** Wall state; `null` when there is no wall (never opened, or cleared). */
export interface QaState {
  open: boolean;
  opened_at: number;
  touched_at: number;
  /** A throttled `qa.votes` push is pending at this time. */
  due_at: number | null;
}

export type QaPatch = Partial<{ answered: boolean; pinned: boolean; hidden: boolean }>;

const COLS = 'id, user_id, text, created_at, votes, answered, pinned, hidden';

export function publicQuestion(r: QuestionRow, staff: boolean): QaQuestion {
  return {
    id: r.id,
    text: r.text,
    created_at: r.created_at,
    votes: r.votes,
    answered: r.answered === 1,
    pinned: r.pinned === 1,
    ...(staff ? { hidden: r.hidden === 1 } : {}),
  };
}

export class QaStore {
  constructor(
    private readonly sql: SqlStorage,
    create = true,
  ) {
    if (create) sql.exec(QA_SCHEMA);
  }

  state(): QaState | null {
    const r = this.sql
      .exec<{ open: number; opened_at: number; touched_at: number; due_at: number | null }>(
        `SELECT open, opened_at, touched_at, due_at FROM live_qa_state WHERE id = 1`,
      )
      .toArray()[0];
    return r ? { open: r.open === 1, opened_at: r.opened_at, touched_at: r.touched_at, due_at: r.due_at } : null;
  }

  isOpen(): boolean {
    return this.state()?.open === true;
  }

  /** Opens the wall; an existing (switched-off) list carries on. */
  setOpen(open: boolean, t: number): void {
    if (open)
      this.sql.exec(
        `INSERT INTO live_qa_state (id, open, opened_at, touched_at, due_at) VALUES (1, 1, ?, ?, NULL)
         ON CONFLICT (id) DO UPDATE SET open = 1, opened_at = CASE WHEN open = 1 THEN opened_at ELSE excluded.opened_at END,
           touched_at = excluded.touched_at`,
        t,
        t,
      );
    else this.sql.exec(`UPDATE live_qa_state SET open = 0, touched_at = ? WHERE id = 1`, t);
  }

  /** Deletes the wall and every question and vote. */
  clear(): void {
    this.sql.exec(`DELETE FROM live_qa_vote`);
    this.sql.exec(`DELETE FROM live_qa_question`);
    this.sql.exec(`DELETE FROM live_qa_state`);
  }

  touch(t: number): void {
    this.sql.exec(`UPDATE live_qa_state SET touched_at = ? WHERE id = 1`, t);
  }

  /** True only when this call set the due time — the caller arms the alarm then, and only then. */
  markDue(at: number): boolean {
    return this.sql.exec(`UPDATE live_qa_state SET due_at = ? WHERE id = 1 AND due_at IS NULL`, at).rowsWritten > 0;
  }

  question(id: string): QuestionRow | null {
    return this.sql.exec<QuestionRow>(`SELECT ${COLS} FROM live_qa_question WHERE id = ?`, id).toArray()[0] ?? null;
  }

  /** Visible questions the user has posted (the per-student cap). */
  countMine(userId: string): number {
    return this.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM live_qa_question WHERE user_id = ? AND hidden = 0`, userId).one().n;
  }

  count(): number {
    return this.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM live_qa_question`).one().n;
  }

  /** The user's latest question time (the per-student cooldown); hidden ones count too. */
  lastAskedAt(userId: string): number | null {
    return this.sql.exec<{ at: number | null }>(`SELECT MAX(created_at) AS at FROM live_qa_question WHERE user_id = ?`, userId).one().at;
  }

  add(id: string, userId: string, text: string, t: number): QuestionRow {
    this.sql.exec(`INSERT INTO live_qa_question (id, user_id, text, created_at) VALUES (?, ?, ?, ?)`, id, userId, text, t);
    return this.question(id) as QuestionRow;
  }

  remove(id: string): void {
    this.sql.exec(`DELETE FROM live_qa_vote WHERE question_id = ?`, id);
    this.sql.exec(`DELETE FROM live_qa_question WHERE id = ?`, id);
  }

  /** Idempotent: true when the vote changed (the count moved). */
  vote(id: string, userId: string, up: boolean): boolean {
    const changed = up
      ? this.sql.exec(`INSERT OR IGNORE INTO live_qa_vote (question_id, user_id) VALUES (?, ?)`, id, userId).rowsWritten > 0
      : this.sql.exec(`DELETE FROM live_qa_vote WHERE question_id = ? AND user_id = ?`, id, userId).rowsWritten > 0;
    if (changed) this.sql.exec(`UPDATE live_qa_question SET votes = votes + ?, dirty = 1 WHERE id = ?`, up ? 1 : -1, id);
    return changed;
  }

  patch(id: string, p: QaPatch): QuestionRow | null {
    const sets: string[] = [];
    const args: number[] = [];
    for (const k of ['answered', 'pinned', 'hidden'] as const) {
      const v = p[k];
      if (v === undefined) continue;
      sets.push(`${k} = ?`);
      args.push(v ? 1 : 0);
    }
    if (sets.length > 0) this.sql.exec(`UPDATE live_qa_question SET ${sets.join(', ')} WHERE id = ?`, ...args, id);
    return this.question(id);
  }

  /** Vote counts changed since the last push (visible questions only), and clears the marks. */
  takeDirty(): { id: string; votes: number }[] {
    const rows = this.sql
      .exec<{ id: string; votes: number }>(`SELECT id, votes FROM live_qa_question WHERE dirty = 1 AND hidden = 0 ORDER BY id`)
      .toArray();
    this.sql.exec(`UPDATE live_qa_question SET dirty = 0 WHERE dirty = 1`);
    this.sql.exec(`UPDATE live_qa_state SET due_at = NULL WHERE id = 1`);
    return rows;
  }

  /** Pinned first, then by votes, then oldest first (clients may re-sort by time). */
  view(userId: string, staff: boolean): QaView {
    const s = this.state();
    const rows = this.sql
      .exec<QuestionRow>(
        `SELECT ${COLS} FROM live_qa_question ${staff ? '' : 'WHERE hidden = 0'}
         ORDER BY pinned DESC, votes DESC, created_at ASC, id ASC LIMIT ?`,
        POLICY.LIVE_QA_MAX_QUESTIONS,
      )
      .toArray();
    const voted = staff
      ? new Set<string>()
      : new Set(
          this.sql
            .exec<{ question_id: string }>(`SELECT question_id FROM live_qa_vote WHERE user_id = ?`, userId)
            .toArray()
            .map((r) => r.question_id),
        );
    return {
      open: s?.open === true,
      opened_at: s?.open === true ? s.opened_at : null,
      questions: rows.map((r) =>
        staff ? publicQuestion(r, true) : { ...publicQuestion(r, false), mine: r.user_id === userId, voted: voted.has(r.id) },
      ),
    };
  }

  /** One question as this user sees it. */
  viewOne(r: QuestionRow, userId: string, staff: boolean): QaQuestion {
    if (staff) return publicQuestion(r, true);
    const voted = this.sql.exec(`SELECT 1 FROM live_qa_vote WHERE question_id = ? AND user_id = ?`, r.id, userId).toArray().length > 0;
    return { ...publicQuestion(r, false), mine: r.user_id === userId, voted };
  }
}
