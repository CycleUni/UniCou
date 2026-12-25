/**
 * Live class feedback (T-FBK-03, S-FBK-02 one-tap feedback; D-17; SDD §22.18). Students tap one of four choices at
 * any time while the teacher has feedback switched on; staff see the share of each choice and a per-minute
 * trend. Always anonymous: identities are kept only so each student counts once (their latest choice wins)
 * and never leave this object. Votes expire after LIVE_FEEDBACK_TTL so the share tracks the class right now.
 *
 * Storage is this object only. Nothing is written to D1 — not while open, not after: the data is an
 * anonymous, short-lived pulse with no grading or reporting use, so there is nothing to flush (SDD §22.18).
 * Turning feedback off (or the class ending, the course closing, LIVE_IDLE_CLOSE without a vote) deletes it.
 */
import { POLICY } from '../../../lib/policy';

export const FEEDBACK_CHOICES = ['ok', 'lost', 'fast', 'slow'] as const;
export type FeedbackChoice = (typeof FEEDBACK_CHOICES)[number];
export type FeedbackCounts = Record<FeedbackChoice, number>;

export const FEEDBACK_SCHEMA = `
CREATE TABLE IF NOT EXISTS live_feedback (
  user_id TEXT PRIMARY KEY,
  choice TEXT NOT NULL,
  at INTEGER NOT NULL
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS ix_lf_at ON live_feedback (at);
CREATE TABLE IF NOT EXISTS live_feedback_trend (
  minute INTEGER PRIMARY KEY,
  ok INTEGER NOT NULL,
  lost INTEGER NOT NULL,
  fast INTEGER NOT NULL,
  slow INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS live_feedback_state (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  open INTEGER NOT NULL,
  opened_at INTEGER NOT NULL,
  round INTEGER NOT NULL,
  touched_at INTEGER NOT NULL,
  due_at INTEGER
);
`;

/** Switch state; `null` when feedback is off. */
export type FeedbackSwitch = {
  opened_at: number;
  /** Bumped by every open and reset: a client drops its own highlighted choice when the round changes. */
  round: number;
  /** Last vote or teacher action (idle close after LIVE_IDLE_CLOSE). */
  touched_at: number;
  /** A throttled `feedback.update` to staff is pending at this time. */
  due_at: number | null;
};

export interface FeedbackTrendPoint {
  /** Start of the minute (server ms). */
  at: number;
  counts: FeedbackCounts;
}

/** Staff view (snapshot `feedback`, `feedback.update` data). */
export interface FeedbackStats {
  open: boolean;
  opened_at: number | null;
  round: number;
  counts: FeedbackCounts;
  /** Students with a current (unexpired) choice: the denominator of every share. */
  responders: number;
  trend: FeedbackTrendPoint[];
}

/** Student view: on/off and the student's own current choice. */
export interface FeedbackMine {
  open: boolean;
  opened_at: number | null;
  round: number;
  mine: { choice: FeedbackChoice; expires_at: number } | null;
}

export const zeroCounts = (): FeedbackCounts => ({ ok: 0, lost: 0, fast: 0, slow: 0 });

export const isFeedbackChoice = (v: unknown): v is FeedbackChoice =>
  typeof v === 'string' && (FEEDBACK_CHOICES as readonly string[]).includes(v);

/** Minute bucket a time falls in. */
export const trendMinute = (t: number) => Math.floor(t / POLICY.LIVE_FEEDBACK_TREND_BUCKET_MS) * POLICY.LIVE_FEEDBACK_TREND_BUCKET_MS;

export class FeedbackStore {
  constructor(
    private readonly sql: SqlStorage,
    create = true,
  ) {
    if (create) sql.exec(FEEDBACK_SCHEMA);
  }

  state(): FeedbackSwitch | null {
    return (
      this.sql
        .exec<FeedbackSwitch>(`SELECT opened_at, round, touched_at, due_at FROM live_feedback_state WHERE id = 1 AND open = 1`)
        .toArray()[0] ?? null
    );
  }

  /** The row outlives a close so a reopen still moves the round on. */
  private round(): number {
    return this.sql.exec<{ r: number }>(`SELECT COALESCE(MAX(round), 0) AS r FROM live_feedback_state`).one().r;
  }

  open(t: number): FeedbackSwitch {
    this.clearVotes(true);
    const round = this.round() + 1;
    this.sql.exec(
      `INSERT INTO live_feedback_state (id, open, opened_at, round, touched_at, due_at) VALUES (1, 1, ?, ?, ?, NULL)
       ON CONFLICT (id) DO UPDATE SET open = 1, opened_at = excluded.opened_at, round = excluded.round,
         touched_at = excluded.touched_at, due_at = NULL`,
      t,
      round,
      t,
    );
    return { opened_at: t, round, touched_at: t, due_at: null };
  }

  close(): void {
    this.clearVotes(true);
    this.sql.exec(`UPDATE live_feedback_state SET open = 0, due_at = NULL WHERE id = 1`);
  }

  /** New round: votes go, the trend stays (the drop shows where the teacher reset). */
  reset(t: number): FeedbackSwitch | null {
    const s = this.state();
    if (s === null) return null;
    this.clearVotes(false);
    this.sql.exec(`UPDATE live_feedback_state SET round = round + 1, touched_at = ? WHERE id = 1 AND open = 1`, t);
    this.recordTrend(t);
    return this.state();
  }

  touch(t: number): void {
    this.sql.exec(`UPDATE live_feedback_state SET touched_at = ? WHERE id = 1`, t);
  }

  /**
   * Marks a staff push due (keeps an earlier pending one: at most one per throttle window). True only
   * when this call set it — the caller arms the alarm then, and only then.
   */
  markDue(at: number): boolean {
    return this.sql.exec(`UPDATE live_feedback_state SET due_at = ? WHERE id = 1 AND open = 1 AND due_at IS NULL`, at).rowsWritten > 0;
  }

  clearDue(): void {
    this.sql.exec(`UPDATE live_feedback_state SET due_at = NULL WHERE id = 1`);
  }

  /** Latest choice wins; `null` withdraws it. */
  vote(userId: string, choice: FeedbackChoice | null, t: number): void {
    if (choice === null) this.sql.exec(`DELETE FROM live_feedback WHERE user_id = ?`, userId);
    else
      this.sql.exec(
        `INSERT INTO live_feedback (user_id, choice, at) VALUES (?, ?, ?)
         ON CONFLICT (user_id) DO UPDATE SET choice = excluded.choice, at = excluded.at`,
        userId,
        choice,
        t,
      );
    this.recordTrend(t);
  }

  mine(userId: string, t: number): { choice: FeedbackChoice; expires_at: number } | null {
    const r = this.sql.exec<{ choice: string; at: number }>(`SELECT choice, at FROM live_feedback WHERE user_id = ?`, userId).toArray()[0];
    if (!r || !isFeedbackChoice(r.choice) || r.at + POLICY.LIVE_FEEDBACK_TTL <= t) return null;
    return { choice: r.choice, expires_at: r.at + POLICY.LIVE_FEEDBACK_TTL };
  }

  /** Drops votes older than the TTL; true when any went (the counts changed). */
  expire(t: number): boolean {
    const n = this.sql.exec(`DELETE FROM live_feedback WHERE at <= ?`, t - POLICY.LIVE_FEEDBACK_TTL).rowsWritten;
    if (n > 0) this.recordTrend(t);
    return n > 0;
  }

  /** When the oldest vote expires (alarm candidate). */
  nextExpiry(): number | null {
    const r = this.sql.exec<{ at: number | null }>(`SELECT MIN(at) AS at FROM live_feedback`).one();
    return r.at === null ? null : r.at + POLICY.LIVE_FEEDBACK_TTL;
  }

  counts(): FeedbackCounts {
    const c = zeroCounts();
    for (const r of this.sql.exec<{ choice: string; n: number }>(`SELECT choice, COUNT(*) AS n FROM live_feedback GROUP BY choice`)) {
      if (isFeedbackChoice(r.choice)) c[r.choice] = r.n;
    }
    return c;
  }

  stats(): FeedbackStats {
    const s = this.state();
    const counts = this.counts();
    const trend = this.sql
      .exec<{ minute: number } & FeedbackCounts>(`SELECT minute, ok, lost, fast, slow FROM live_feedback_trend ORDER BY minute`)
      .toArray()
      .map(({ minute, ok, lost, fast, slow }) => ({ at: minute, counts: { ok, lost, fast, slow } }));
    return {
      open: s !== null,
      opened_at: s?.opened_at ?? null,
      round: s?.round ?? 0,
      counts,
      responders: counts.ok + counts.lost + counts.fast + counts.slow,
      trend,
    };
  }

  view(userId: string, t: number): FeedbackMine {
    const s = this.state();
    return { open: s !== null, opened_at: s?.opened_at ?? null, round: s?.round ?? 0, mine: s === null ? null : this.mine(userId, t) };
  }

  /** The minute's point is the counts after its last change; older points beyond the cap are dropped. */
  private recordTrend(t: number): void {
    const c = this.counts();
    const minute = trendMinute(t);
    this.sql.exec(
      `INSERT INTO live_feedback_trend (minute, ok, lost, fast, slow) VALUES (?, ?, ?, ?, ?)
       ON CONFLICT (minute) DO UPDATE SET ok = excluded.ok, lost = excluded.lost, fast = excluded.fast, slow = excluded.slow`,
      minute,
      c.ok,
      c.lost,
      c.fast,
      c.slow,
    );
    this.sql.exec(
      `DELETE FROM live_feedback_trend WHERE minute < ?`,
      minute - (POLICY.LIVE_FEEDBACK_TREND_MAX - 1) * POLICY.LIVE_FEEDBACK_TREND_BUCKET_MS,
    );
  }

  private clearVotes(withTrend: boolean): void {
    this.sql.exec(`DELETE FROM live_feedback`);
    if (withTrend) this.sql.exec(`DELETE FROM live_feedback_trend`);
  }
}
