/**
 * The 30-second class pulse (SDD §22.57; P1-19): the teacher asks, every student answers three axes once, and only
 * class totals come out. It sits next to the always-on class feedback (§22.18) but keeps nothing about a person:
 *  - a student's choices are added to counters and never stored beside anything that names them;
 *  - "already answered" is a keyed hash of the user id under a random per-pulse salt, in a table with no choice;
 *  - ending the pulse deletes the salt and the hashes. A pulse with fewer than PULSE_MIN_RESPONDERS answers keeps
 *    no totals at all, only the number of answers.
 * Staff see the number of answers while it runs and the totals once it has ended, so a total never moves while
 * someone is watching who taps. This object only: nothing is written to D1.
 */
import { createHmac, randomBytes } from 'node:crypto';
import { POLICY } from '../../../lib/policy';

export const PULSE_AXES = {
  understanding: ['clear', 'partly', 'lost'],
  pace: ['slow', 'ok', 'fast'],
  volume: ['quiet', 'ok', 'loud'],
} as const;
export type PulseAxis = keyof typeof PULSE_AXES;
export type PulseAnswer = { [A in PulseAxis]: (typeof PULSE_AXES)[A][number] };
export type PulseCounts = { [A in PulseAxis]: Record<(typeof PULSE_AXES)[A][number], number> };

export type PulseAlert = 'reteach' | 'slow_down' | 'speed_up' | 'louder' | 'quieter';

export interface PulseResult {
  round: number;
  at: number;
  responders: number;
  /** null: too few answers to break down. */
  counts: PulseCounts | null;
  alerts: PulseAlert[];
}

/** Staff view (snapshot `pulse`, `pulse.result` data). */
export interface PulseStats {
  round: number;
  running: { ends_at: number; responders: number } | null;
  /** Ended pulses of this class, oldest first. */
  results: PulseResult[];
}

/** Student view: whether one is running and whether this student already answered it. */
export interface PulseMine {
  round: number;
  running: { ends_at: number; answered: boolean } | null;
}

/** Fixed rules over one pulse's totals, most urgent first. */
export function pulseAlerts(counts: PulseCounts, responders: number): PulseAlert[] {
  if (responders < POLICY.PULSE_MIN_RESPONDERS) return [];
  const over = (n: number, at: number) => n >= responders * at;
  const out: PulseAlert[] = [];
  if (over(counts.understanding.lost, POLICY.PULSE_LOST_AT)) out.push('reteach');
  if (over(counts.pace.fast, POLICY.PULSE_PACE_AT)) out.push('slow_down');
  else if (over(counts.pace.slow, POLICY.PULSE_PACE_AT)) out.push('speed_up');
  if (over(counts.volume.quiet, POLICY.PULSE_VOLUME_AT)) out.push('louder');
  else if (over(counts.volume.loud, POLICY.PULSE_VOLUME_AT)) out.push('quieter');
  return out;
}

const zeroCounts = (): PulseCounts => ({
  understanding: { clear: 0, partly: 0, lost: 0 },
  pace: { slow: 0, ok: 0, fast: 0 },
  volume: { quiet: 0, ok: 0, loud: 0 },
});

export const SCHEMA = `
CREATE TABLE IF NOT EXISTS live_pulse (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  round INTEGER NOT NULL,
  ends_at INTEGER,
  salt TEXT,
  due_at INTEGER
);
CREATE TABLE IF NOT EXISTS live_pulse_voters (token TEXT PRIMARY KEY) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS live_pulse_counts (
  axis TEXT NOT NULL,
  choice TEXT NOT NULL,
  n INTEGER NOT NULL,
  PRIMARY KEY (axis, choice)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS live_pulse_results (
  round INTEGER PRIMARY KEY,
  at INTEGER NOT NULL,
  responders INTEGER NOT NULL,
  counts_json TEXT
);
`;

export interface RunningPulse {
  round: number;
  ends_at: number;
  salt: string;
  /** A throttled `pulse.update` to staff is pending at this time. */
  due_at: number | null;
}

export class PulseStore {
  constructor(
    private readonly sql: SqlStorage,
    create = true,
  ) {
    if (create) sql.exec(SCHEMA);
  }

  running(): RunningPulse | null {
    return (
      this.sql
        .exec<{ round: number; ends_at: number; salt: string; due_at: number | null }>(
          `SELECT round, ends_at, salt, due_at FROM live_pulse WHERE id = 1 AND ends_at IS NOT NULL`,
        )
        .toArray()[0] ?? null
    );
  }

  private round(): number {
    return this.sql.exec<{ r: number }>(`SELECT COALESCE(MAX(round), 0) AS r FROM live_pulse`).one().r;
  }

  start(t: number): RunningPulse {
    this.drop();
    // Results of an earlier class that was never ended do not belong on this one's trend.
    this.sql.exec(`DELETE FROM live_pulse_results WHERE at <= ?`, t - POLICY.LIVE_IDLE_CLOSE);
    const p: RunningPulse = {
      round: this.round() + 1,
      ends_at: t + POLICY.PULSE_DURATION_MS,
      salt: randomBytes(32).toString('hex'),
      due_at: null,
    };
    this.sql.exec(
      `INSERT INTO live_pulse (id, round, ends_at, salt, due_at) VALUES (1, ?, ?, ?, NULL)
       ON CONFLICT (id) DO UPDATE SET round = excluded.round, ends_at = excluded.ends_at, salt = excluded.salt, due_at = NULL`,
      p.round,
      p.ends_at,
      p.salt,
    );
    return p;
  }

  private token(p: RunningPulse, userId: string): string {
    return createHmac('sha256', p.salt).update(userId).digest('hex');
  }

  answered(p: RunningPulse, userId: string): boolean {
    return this.sql.exec(`SELECT 1 FROM live_pulse_voters WHERE token = ?`, this.token(p, userId)).toArray().length > 0;
  }

  /** The first answer counts; false = this student had already answered. The caller runs it in a transaction. */
  answer(p: RunningPulse, userId: string, a: PulseAnswer): boolean {
    if (this.answered(p, userId)) return false;
    this.sql.exec(`INSERT INTO live_pulse_voters (token) VALUES (?)`, this.token(p, userId));
    for (const axis of Object.keys(PULSE_AXES) as PulseAxis[])
      this.sql.exec(
        `INSERT INTO live_pulse_counts (axis, choice, n) VALUES (?, ?, 1) ON CONFLICT (axis, choice) DO UPDATE SET n = n + 1`,
        axis,
        a[axis],
      );
    return true;
  }

  responders(): number {
    return this.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM live_pulse_voters`).one().n;
  }

  /** Marks a staff push due (keeps an earlier pending one); true when one was newly scheduled. */
  markDue(at: number): boolean {
    return this.sql.exec(`UPDATE live_pulse SET due_at = ? WHERE id = 1 AND ends_at IS NOT NULL AND due_at IS NULL`, at).rowsWritten > 0;
  }

  clearDue(): void {
    this.sql.exec(`UPDATE live_pulse SET due_at = NULL WHERE id = 1`);
  }

  /** Ends the running pulse: its totals go to the results, everything about who answered is deleted. */
  finish(t: number): void {
    const p = this.running();
    if (p === null) return;
    const responders = this.responders();
    let counts: PulseCounts | null = null;
    if (responders >= POLICY.PULSE_MIN_RESPONDERS) {
      counts = zeroCounts();
      for (const r of this.sql.exec<{ axis: string; choice: string; n: number }>(`SELECT axis, choice, n FROM live_pulse_counts`))
        Object.assign((counts as unknown as Record<string, object>)[r.axis] ?? {}, { [r.choice]: r.n });
    }
    this.sql.exec(
      `INSERT OR REPLACE INTO live_pulse_results (round, at, responders, counts_json) VALUES (?, ?, ?, ?)`,
      p.round,
      t,
      responders,
      counts === null ? null : JSON.stringify(counts),
    );
    this.sql.exec(`DELETE FROM live_pulse_results WHERE round <= ?`, p.round - POLICY.PULSE_RESULTS_MAX);
    this.drop();
  }

  /** The class is over: the running pulse and the trend go. The round counter stays. */
  clear(): void {
    this.drop();
    this.sql.exec(`DELETE FROM live_pulse_results`);
  }

  private drop(): void {
    this.sql.exec(`DELETE FROM live_pulse_voters`);
    this.sql.exec(`DELETE FROM live_pulse_counts`);
    this.sql.exec(`UPDATE live_pulse SET ends_at = NULL, salt = NULL, due_at = NULL WHERE id = 1`);
  }

  stats(): PulseStats {
    const p = this.running();
    const results = this.sql
      .exec<{ round: number; at: number; responders: number; counts_json: string | null }>(
        `SELECT round, at, responders, counts_json FROM live_pulse_results ORDER BY round`,
      )
      .toArray()
      .map((r): PulseResult => {
        const counts = r.counts_json === null ? null : (JSON.parse(r.counts_json) as PulseCounts);
        return {
          round: r.round,
          at: r.at,
          responders: r.responders,
          counts,
          alerts: counts === null ? [] : pulseAlerts(counts, r.responders),
        };
      });
    return { round: this.round(), running: p === null ? null : { ends_at: p.ends_at, responders: this.responders() }, results };
  }

  view(userId: string): PulseMine {
    const p = this.running();
    return { round: this.round(), running: p === null ? null : { ends_at: p.ends_at, answered: this.answered(p, userId) } };
  }
}
