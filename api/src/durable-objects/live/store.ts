import { deleteDrafts, EXAM_DRAFT_SCHEMA } from './units/examDraft';
import { FEEDBACK_SCHEMA } from './units/feedback';
import { deletePeerData, PEER_SCHEMA } from './units/peerStore';
import { QA_SCHEMA } from './units/qa';

/**
 * CourseLive DO storage (SQLite storage API, SDD §8.4). Created idempotently on construction.
 * Everything needed to resume after eviction lives here — nothing load-bearing is kept in memory.
 *
 * Rows written are the scarcest free allowance (100,000 a day; every index entry and every delete counts), so the tables
 * written per person are WITHOUT ROWID (one row, not a row plus its key index), keyed by their unit first, and carry no
 * other index: a unit's rows are few, and sorting them on read is free by comparison (SDD §22.77).
 */

export const SCHEMA = `
CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT NOT NULL) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS live_units (
  unit_id TEXT PRIMARY KEY,
  kind TEXT NOT NULL,
  run_no INTEGER NOT NULL DEFAULT 1,
  phase TEXT NOT NULL,
  opened_at INTEGER NOT NULL,
  ends_at INTEGER,
  hard_close_at INTEGER NOT NULL,
  effective_end_at INTEGER,
  close_reason TEXT,
  sealed_at INTEGER,
  sealed_count INTEGER,
  sealed_rev_sum INTEGER,
  sealed_sub_count INTEGER,
  flush_step TEXT,
  flush_cursor INTEGER NOT NULL DEFAULT 0,
  flush_attempts INTEGER NOT NULL DEFAULT 0,
  next_retry_at INTEGER,
  purge_after INTEGER,
  phase_changed_at INTEGER NOT NULL,
  config_json TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS live_checkins (
  attendance_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  lseq INTEGER NOT NULL,
  status TEXT NOT NULL,
  leave_type TEXT,
  checked_in_at INTEGER,
  source TEXT NOT NULL,
  lat REAL,
  lng REAL,
  accuracy_m REAL,
  distance_m REAL,
  gps_flag TEXT NOT NULL,
  device_id TEXT,
  updated_by TEXT,
  updated_at INTEGER NOT NULL,
  rev INTEGER NOT NULL,
  mock_location INTEGER,
  PRIMARY KEY (attendance_id, user_id)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS live_submissions (
  activity_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  respondent_key TEXT NOT NULL,
  id TEXT NOT NULL,
  lseq INTEGER NOT NULL,
  user_id TEXT NOT NULL,
  group_id TEXT,
  status TEXT NOT NULL,
  started_at INTEGER,
  submitted_at INTEGER,
  rev INTEGER NOT NULL,
  PRIMARY KEY (activity_id, run_no, respondent_key)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS live_answers (
  item_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  respondent_key TEXT NOT NULL,
  activity_id TEXT NOT NULL,
  id TEXT NOT NULL,
  submission_id TEXT NOT NULL,
  lseq INTEGER NOT NULL,
  user_id TEXT NOT NULL,
  group_id TEXT,
  answer_json TEXT NOT NULL,
  is_correct INTEGER,
  submitted_at INTEGER NOT NULL,
  rev INTEGER NOT NULL,
  PRIMARY KEY (activity_id, run_no, respondent_key, item_id)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS status_outbox (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  unit_id TEXT NOT NULL,
  kind TEXT NOT NULL,
  target TEXT NOT NULL,
  allowed_from TEXT NOT NULL,
  fields_json TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  next_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS idem (
  user_id TEXT NOT NULL,
  key TEXT NOT NULL,
  unit_id TEXT NOT NULL,
  hash TEXT NOT NULL,
  response_json TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, key)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS live_monitor_away (
  activity_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  at INTEGER NOT NULL,
  PRIMARY KEY (activity_id, user_id)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS live_exam_windows (
  activity_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  user_id TEXT NOT NULL,
  extra_sec INTEGER,
  multiplier_pct INTEGER,
  makeup_starts_at INTEGER,
  makeup_ends_at INTEGER,
  PRIMARY KEY (activity_id, user_id)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS events (
  ring INTEGER NOT NULL DEFAULT 0,
  seq INTEGER NOT NULL,
  type TEXT NOT NULL,
  audience TEXT NOT NULL,
  data_json TEXT NOT NULL,
  ts INTEGER NOT NULL,
  evicted INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (ring, seq)
) WITHOUT ROWID;
`;

/** The two event rings (`events.ring`): what a group hears, and what only one person does (`user:<id>`). */
const BROADCAST_RING = 0;
const PERSONAL_RING = 1;
/** meta key: the newest seq dropped other than by a full ring (init; older code kept its personal evictions here too). */
const EVICTED_SEQ = 'user_evicted_seq';

export type UnitKind = 'attendance' | 'activity';
export type LivePhase = 'open' | 'closing' | 'flushing' | 'flush_failed' | 'closed';

export type UnitRow = {
  unit_id: string;
  kind: UnitKind;
  run_no: number;
  phase: LivePhase;
  opened_at: number;
  ends_at: number | null;
  hard_close_at: number;
  effective_end_at: number | null;
  close_reason: string | null;
  sealed_at: number | null;
  sealed_count: number | null;
  sealed_rev_sum: number | null;
  sealed_sub_count: number | null;
  flush_step: string | null;
  flush_cursor: number;
  flush_attempts: number;
  next_retry_at: number | null;
  purge_after: number | null;
  phase_changed_at: number;
  config_json: string;
};

export type CheckinRow = {
  attendance_id: string;
  user_id: string;
  lseq: number;
  status: 'on_time' | 'late' | 'absent' | 'leave';
  leave_type: string | null;
  checked_in_at: number | null;
  source: 'self' | 'staff' | 'system';
  lat: number | null;
  lng: number | null;
  accuracy_m: number | null;
  distance_m: number | null;
  gps_flag: 'none' | 'out_of_range' | 'low_accuracy' | 'confirmed';
  device_id: string | null;
  updated_by: string | null;
  updated_at: number;
  rev: number;
  /** 1 = the app reported a mocked location; null = not reported. */
  mock_location: number | null;
  /** The request that made this check-in (requestJson; column added by units/examStore); a staff change leaves it. */
  request_json?: string | null;
};

/** One changed record as `attendance.updated` carries it: enough for a list to show it and to send its next override. */
export type CheckinChange = Pick<CheckinRow, 'user_id' | 'status' | 'gps_flag' | 'rev' | 'checked_in_at' | 'leave_type'>;
export const checkinChange = (r: CheckinChange): CheckinChange => ({
  user_id: r.user_id,
  status: r.status,
  gps_flag: r.gps_flag,
  rev: r.rev,
  checked_in_at: r.checked_in_at,
  leave_type: r.leave_type,
});

export type SubmissionRow = {
  activity_id: string;
  run_no: number;
  respondent_key: string;
  id: string;
  lseq: number;
  user_id: string;
  group_id: string | null;
  status: string;
  started_at: number | null;
  submitted_at: number | null;
  rev: number;
  /** M5-B06 (column added by units/examStore): exam order seed. */
  order_seed?: number | null;
  /** T-EXAM-13 (column added by units/examStore): the paper's item ids as JSON, drawn when it was opened. */
  assigned_json?: string | null;
  /** SDD §22.70 (column added by units/examStore): 1 = the held draft, taken by a `from_draft` hand-in. */
  from_draft?: number | null;
};

/** T-EXAM-14: a student's individual window of an exam unit's run, synced from D1 exam_windows (SDD §22.32.3). */
export type ExamWindowRow = {
  activity_id: string;
  run_no: number;
  user_id: string;
  extra_sec: number | null;
  multiplier_pct: number | null;
  makeup_starts_at: number | null;
  makeup_ends_at: number | null;
};

export type AnswerRow = {
  item_id: string;
  run_no: number;
  respondent_key: string;
  activity_id: string;
  id: string;
  submission_id: string;
  lseq: number;
  user_id: string;
  group_id: string | null;
  answer_json: string;
  is_correct: number | null;
  submitted_at: number;
  rev: number;
  /** M5-B06 (column added by units/examStore): automatic exam score. */
  score?: number | null;
  /** The request that made rev 1 (requestJson; column added by units/examStore); the request of a later rev has its own row in `idem`. */
  request_json?: string | null;
};

export type OutboxRow = {
  id: number;
  unit_id: string;
  kind: UnitKind;
  target: string;
  allowed_from: string;
  fields_json: string;
  attempts: number;
  next_at: number;
};

/** An accepted request as its repeat is answered: the same key and body get `response_json`, another body is refused. */
export type AcceptedRequest = { hash: string; unit_id: string; response_json: string };

/**
 * The request behind a new check-in or answer, for that row's own `request_json`: an accepted write then costs no second row
 * in `idem`. Only the first request of a row goes here, so the retry of an older one never replaces a later answer.
 */
export const requestJson = (userId: string, key: string, hash: string, response: unknown): string =>
  JSON.stringify({ user_id: userId, key, hash, response });

/** `row`'s own request, if it is this one (a group's answer is shared: the user must match too). */
export function requestOf(
  row: { request_json?: string | null } | null,
  unitId: string,
  userId: string,
  key: string,
): AcceptedRequest | null {
  if (row?.request_json == null) return null;
  const r = JSON.parse(row.request_json) as { user_id: string; key: string; hash: string; response: unknown };
  return r.user_id === userId && r.key === key ? { hash: r.hash, unit_id: unitId, response_json: JSON.stringify(r.response) } : null;
}

/** The tables that became WITHOUT ROWID (init converts the ones older code made). */
const COMPACT_TABLES = [
  'meta',
  'live_checkins',
  'live_submissions',
  'live_answers',
  'idem',
  'live_monitor_away',
  'live_exam_windows',
  'live_exam_drafts',
  'live_peer_reviews',
  'live_peer_targets',
  'live_feedback',
  'live_qa_question',
  'live_qa_vote',
] as const;
/** What a class fills, a row or more per person: dropped whole when every unit goes at once (dropUnits). */
const CLASS_TABLES = ['live_answers', 'live_submissions', 'live_peer_reviews', 'idem'] as const;
/** An open activity's idle deadline moves in steps of at least this, not by one write per answer. */
const IDLE_STEP_MS = 60_000;

export class Store {
  /** Counter blocks reserved by next(), per key: next value to hand out and the reserved ceiling. */
  private readonly counters = new Map<'lseq' | 'seq', { next: number; ceiling: number }>();
  /** Rows each event ring holds, counted once a wake; Infinity = it has dropped events before, so it is full. */
  private readonly ringRows = new Map<number, number>();

  constructor(readonly sql: SqlStorage) {}

  init(): void {
    const old = this.setRowidTablesAside();
    const replayedTo = this.dropEvents();
    // Every table exists before any row goes back into it.
    this.sql.exec(SCHEMA);
    this.sql.exec(PEER_SCHEMA); // M5-B07 peer reviews and presenting groups
    this.sql.exec(EXAM_DRAFT_SCHEMA); // SDD §22.70 exam drafts
    this.sql.exec(FEEDBACK_SCHEMA); // SDD §22.18
    this.sql.exec(QA_SCHEMA); // SDD §22.21
    this.copyBack(old);
    if (replayedTo > this.userEvictedSeq()) this.setMeta(EVICTED_SEQ, String(replayedTo));
    // DOs created before mock_location existed: CREATE IF NOT EXISTS leaves their table as it was.
    const cols = this.sql.exec<{ name: string }>(`PRAGMA table_info(live_checkins)`).toArray();
    if (!cols.some((c) => c.name === 'mock_location')) this.sql.exec(`ALTER TABLE live_checkins ADD COLUMN mock_location INTEGER`);
  }

  /**
   * The events are only a replay buffer, so a schema change starts it empty instead of copying some 1,200 rows per course
   * (older code also kept both rings under one key). Returns the newest seq dropped: init keeps it as the lowest seq a
   * client may have seen last and still be replayed, so one that missed something gets a snapshot.
   */
  private dropEvents(): number {
    if (this.sql.exec(`SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'events'`).toArray().length === 0) return 0;
    const last = this.sql.exec<{ s: number | null }>(`SELECT MAX(seq) AS s FROM events`).one().s ?? 0;
    this.sql.exec(`DROP TABLE events`);
    this.ringRows.clear();
    return last;
  }

  /** Renames the tables older code made with a rowid out of the way; an index would keep its name, so it is dropped first. */
  private setRowidTablesAside(): string[] {
    const old = COMPACT_TABLES.filter((t) => {
      const made = this.sql.exec<{ sql: string }>(`SELECT sql FROM sqlite_master WHERE type = 'table' AND name = ?`, t).toArray()[0]?.sql;
      return made !== undefined && !/WITHOUT ROWID/i.test(made);
    });
    for (const t of old) {
      const made = this.sql.exec<{ name: string }>(
        `SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = ? AND sql IS NOT NULL`,
        t,
      );
      for (const { name } of made.toArray()) this.sql.exec(`DROP INDEX ${name}`);
      this.sql.exec(`ALTER TABLE ${t} RENAME TO ${t}_rowid`);
    }
    return old;
  }

  /** Moves their rows into the new tables, with any column added since (examStore.ts), and drops them. */
  private copyBack(old: readonly string[]): void {
    const columns = (t: string) => this.sql.exec<{ name: string; type: string }>(`PRAGMA table_info(${t})`).toArray();
    for (const t of old) {
      const have = new Set(columns(t).map((c) => c.name));
      const cols = columns(`${t}_rowid`);
      for (const c of cols) if (!have.has(c.name)) this.sql.exec(`ALTER TABLE ${t} ADD COLUMN ${c.name} ${c.type}`);
      const list = cols.map((c) => c.name).join(', ');
      this.sql.exec(`INSERT INTO ${t} (${list}) SELECT ${list} FROM ${t}_rowid`);
      this.sql.exec(`DROP TABLE ${t}_rowid`);
    }
  }

  meta(k: string): string | null {
    const rows = this.sql.exec<{ v: string }>(`SELECT v FROM meta WHERE k = ?`, k).toArray();
    return rows[0]?.v ?? null;
  }

  setMeta(k: string, v: string): void {
    this.sql.exec(`INSERT INTO meta (k, v) VALUES (?, ?) ON CONFLICT (k) DO UPDATE SET v = excluded.v`, k, v);
  }

  deleteMeta(k: string): void {
    this.sql.exec(`DELETE FROM meta WHERE k = ?`, k);
  }

  /**
   * Monotonic counter in meta (lseq, seq), allocated in blocks: meta holds the reserved ceiling, written
   * once per block instead of once per row or event (a class hands out thousands). Values are unique and
   * increasing within a wake; a wake resumes above the ceiling, so the unused tail of a block is skipped
   * and gaps are normal — readers must not treat the ceiling as the last value handed out (resume reads
   * the newest event's seq, not meta). A transaction that rolls back after reserving leaves the in-memory
   * block ahead of meta, which only skips values; reuse after an eviction is then safe because the
   * rolled-back rows never existed. One Store per object is assumed, as in CourseLive: a second live
   * instance would reserve its own block above the ceiling, still unique, but interleaved.
   */
  next(k: 'lseq' | 'seq'): number {
    let block = this.counters.get(k);
    if (block === undefined || block.next > block.ceiling) {
      const ceiling = Number(this.meta(k) ?? '0') + 64;
      this.setMeta(k, String(ceiling));
      block = { next: ceiling - 63, ceiling };
      this.counters.set(k, block);
    }
    return block.next++;
  }

  unit(id: string): UnitRow | null {
    return this.sql.exec<UnitRow>(`SELECT * FROM live_units WHERE unit_id = ?`, id).toArray()[0] ?? null;
  }

  units(): UnitRow[] {
    return this.sql.exec<UnitRow>(`SELECT * FROM live_units ORDER BY opened_at`).toArray();
  }

  /** Partial update of a unit row. */
  patchUnit(id: string, patch: Partial<Omit<UnitRow, 'unit_id'>>): void {
    const keys = Object.keys(patch);
    if (keys.length === 0) return;
    this.sql.exec(
      `UPDATE live_units SET ${keys.map((k) => `${k} = ?`).join(', ')} WHERE unit_id = ?`,
      ...keys.map((k) => (patch as Record<string, SqlStorageValue>)[k] ?? null),
      id,
    );
  }

  /**
   * Moves an open activity's idle deadline later, never earlier, and only once it lags by IDLE_STEP_MS: a class
   * answering together costs one row a minute, and the deadline (hours away) comes at most that much early.
   */
  extendIdle(unitId: string, idleAt: number): void {
    this.sql.exec(
      `UPDATE live_units SET hard_close_at = ? WHERE unit_id = ? AND kind = 'activity' AND phase = 'open' AND hard_close_at <= ?`,
      idleAt,
      unitId,
      idleAt - IDLE_STEP_MS,
    );
  }

  insertUnit(u: UnitRow): void {
    const keys = Object.keys(u);
    this.sql.exec(
      `INSERT INTO live_units (${keys.join(', ')}) VALUES (${keys.map(() => '?').join(', ')})`,
      ...keys.map((k) => (u as unknown as Record<string, SqlStorageValue>)[k] ?? null),
    );
  }

  deleteUnit(id: string): void {
    this.deleteUnitData(id);
    this.sql.exec(`DELETE FROM idem WHERE unit_id = ?`, id);
    this.sql.exec(`DELETE FROM status_outbox WHERE unit_id = ?`, id);
    this.sql.exec(`DELETE FROM meta WHERE k IN (?, ?)`, `stats_due:${id}`, `exam_due:${id}`);
    this.sql.exec(`DELETE FROM live_units WHERE unit_id = ?`, id);
  }

  /**
   * Deletes every unit held, inside the caller's transaction. A deleted row counts as a row written; a dropped table counts
   * none, only the two rows that make it again, so the class's tables are dropped and made again as they were, columns
   * added since included. Only when all units go: the tables are shared.
   */
  dropUnits(): void {
    for (const t of CLASS_TABLES) {
      if (this.sql.exec(`SELECT 1 FROM ${t} LIMIT 1 OFFSET 2`).toArray().length === 0) continue;
      const made = this.sql
        .exec<{ sql: string }>(`SELECT sql FROM sqlite_master WHERE tbl_name = ? AND sql IS NOT NULL ORDER BY type DESC`, t)
        .toArray();
      this.sql.exec(`DROP TABLE ${t}`);
      for (const { sql } of made) this.sql.exec(sql);
    }
    for (const u of this.units()) this.deleteUnit(u.unit_id);
  }

  /** Drop accepted writes of a unit (purge, or discarding a stale copy before a re-open). */
  deleteUnitData(id: string): void {
    this.sql.exec(`DELETE FROM live_checkins WHERE attendance_id = ?`, id);
    this.sql.exec(`DELETE FROM live_answers WHERE activity_id = ?`, id);
    this.sql.exec(`DELETE FROM live_submissions WHERE activity_id = ?`, id);
    this.sql.exec(`DELETE FROM live_monitor_away WHERE activity_id = ?`, id);
    this.sql.exec(`DELETE FROM live_exam_windows WHERE activity_id = ?`, id);
    deletePeerData(this.sql, id);
    deleteDrafts(this.sql, id);
  }

  checkin(attendanceId: string, userId: string): CheckinRow | null {
    return (
      this.sql.exec<CheckinRow>(`SELECT * FROM live_checkins WHERE attendance_id = ? AND user_id = ?`, attendanceId, userId).toArray()[0] ??
      null
    );
  }

  checkins(attendanceId: string, userIds?: readonly string[]): CheckinRow[] {
    if (userIds === undefined)
      return this.sql.exec<CheckinRow>(`SELECT * FROM live_checkins WHERE attendance_id = ? ORDER BY lseq`, attendanceId).toArray();
    return this.sql
      .exec<CheckinRow>(
        `SELECT * FROM live_checkins WHERE attendance_id = ? AND user_id IN (SELECT value FROM json_each(?))`,
        attendanceId,
        JSON.stringify(userIds),
      )
      .toArray();
  }

  /** The latest `limit` changes of a sheet, oldest first. Sorted here, like answers(). */
  latestCheckins(attendanceId: string, limit: number): CheckinChange[] {
    return this.sql
      .exec<CheckinChange & { lseq: number }>(
        `SELECT user_id, status, gps_flag, rev, checked_in_at, leave_type, lseq FROM live_checkins WHERE attendance_id = ? AND rev >= 1`,
        attendanceId,
      )
      .toArray()
      .sort((a, b) => a.lseq - b.lseq)
      .slice(-limit)
      .map(checkinChange);
  }

  checkinsAfter(attendanceId: string, cursor: number, limit: number): CheckinRow[] {
    return this.sql
      .exec<CheckinRow>(
        `SELECT * FROM live_checkins WHERE attendance_id = ? AND lseq > ? ORDER BY lseq LIMIT ?`,
        attendanceId,
        cursor,
        limit,
      )
      .toArray();
  }

  upsertCheckin(r: CheckinRow): void {
    const keys = Object.keys(r);
    this.sql.exec(
      `INSERT INTO live_checkins (${keys.join(', ')}) VALUES (${keys.map(() => '?').join(', ')})
       ON CONFLICT (attendance_id, user_id) DO UPDATE SET ${keys
         .filter((k) => k !== 'attendance_id' && k !== 'user_id')
         .map((k) => `${k} = excluded.${k}`)
         .join(', ')}`,
      ...keys.map((k) => (r as unknown as Record<string, SqlStorageValue>)[k] ?? null),
    );
  }

  checkinTotals(attendanceId: string): { count: number; revSum: number } {
    const r = this.sql
      .exec<{ n: number; s: number }>(
        `SELECT COUNT(*) AS n, COALESCE(SUM(rev), 0) AS s FROM live_checkins WHERE attendance_id = ? AND rev >= 1`,
        attendanceId,
      )
      .one();
    return { count: r.n, revSum: r.s };
  }

  /**
   * Per-status counts plus the flagged totals, in one statement. It reads the sheet up to three times, so while people check
   * in it runs once per LIVE_STATS_THROTTLE_MS, not on every check-in. needs_review: location out of range / low accuracy /
   * mocked, or a device another student of the same sheet also used; not those staff confirmed. A shared device is the duplicate-device set
   * joined once, which is the same set the EXISTS found row by row (one row per student on a sheet).
   */
  statusCounts(attendanceId: string): Record<string, number> {
    const rows = this.sql
      .exec<{ status: string; n: number; flagged: number | null; needs: number | null }>(
        `SELECT c.status AS status, COUNT(*) AS n,
                SUM(c.gps_flag = 'out_of_range') AS flagged,
                SUM(c.gps_flag <> 'confirmed' AND (c.gps_flag IN ('out_of_range', 'low_accuracy')
                    OR c.mock_location = 1 OR dup.device_id IS NOT NULL)) AS needs
           FROM live_checkins c
           LEFT JOIN (SELECT device_id FROM live_checkins
                       WHERE attendance_id = ? AND device_id IS NOT NULL
                       GROUP BY device_id HAVING COUNT(*) > 1) dup ON dup.device_id = c.device_id
          WHERE c.attendance_id = ?
          GROUP BY c.status`,
        attendanceId,
        attendanceId,
      )
      .toArray();
    return {
      ...Object.fromEntries(rows.map((r) => [r.status, r.n])),
      out_of_range: rows.reduce((sum, r) => sum + (r.flagged ?? 0), 0),
      needs_review: rows.reduce((sum, r) => sum + (r.needs ?? 0), 0),
    };
  }

  /** Students who checked in from a device another student of the same sheet also used. */
  sharedDeviceUsers(attendanceId: string): string[] {
    return this.sql
      .exec<{ user_id: string }>(
        `SELECT user_id FROM live_checkins
          WHERE attendance_id = ? AND device_id IS NOT NULL
            AND device_id IN (SELECT device_id FROM live_checkins WHERE attendance_id = ? AND device_id IS NOT NULL GROUP BY device_id HAVING COUNT(*) > 1)`,
        attendanceId,
        attendanceId,
      )
      .toArray()
      .map((r) => r.user_id);
  }

  // activity answers
  submission(activityId: string, runNo: number, respondentKey: string): SubmissionRow | null {
    return (
      this.sql
        .exec<SubmissionRow>(
          `SELECT * FROM live_submissions WHERE activity_id = ? AND run_no = ? AND respondent_key = ?`,
          activityId,
          runNo,
          respondentKey,
        )
        .toArray()[0] ?? null
    );
  }

  answer(activityId: string, itemId: string, runNo: number, respondentKey: string): AnswerRow | null {
    return (
      this.sql
        .exec<AnswerRow>(
          `SELECT * FROM live_answers WHERE activity_id = ? AND run_no = ? AND respondent_key = ? AND item_id = ?`,
          activityId,
          runNo,
          respondentKey,
          itemId,
        )
        .toArray()[0] ?? null
    );
  }

  /** Oldest first. Sorted here: without an index, ORDER BY makes SQLite count (and bill) every row read twice. */
  answers(activityId: string, runNo: number): AnswerRow[] {
    return this.sql
      .exec<AnswerRow>(`SELECT * FROM live_answers WHERE activity_id = ? AND run_no = ?`, activityId, runNo)
      .toArray()
      .sort((a, b) => a.submitted_at - b.submitted_at || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
  }

  /** One respondent's answers in a run (a student's snapshot / own view reads theirs, not the class's). */
  answersFor(activityId: string, runNo: number, respondentKey: string): AnswerRow[] {
    return this.sql
      .exec<AnswerRow>(
        `SELECT * FROM live_answers WHERE activity_id = ? AND run_no = ? AND respondent_key = ? ORDER BY submitted_at, id`,
        activityId,
        runNo,
        respondentKey,
      )
      .toArray();
  }

  /** Drops a respondent's answers to items not in `keep` (only before the seal: nothing has been flushed). */
  keepAnswers(activityId: string, runNo: number, respondentKey: string, keep: ReadonlySet<string>): void {
    for (const a of this.answersFor(activityId, runNo, respondentKey))
      if (!keep.has(a.item_id))
        this.sql.exec(
          `DELETE FROM live_answers WHERE activity_id = ? AND run_no = ? AND respondent_key = ? AND item_id = ?`,
          activityId,
          runNo,
          respondentKey,
          a.item_id,
        );
  }

  /** Distinct respondents in a run, counted in storage instead of by reading every answer. */
  respondentCount(activityId: string, runNo: number): number {
    return this.sql
      .exec<{ n: number }>(
        `SELECT COUNT(DISTINCT respondent_key) AS n FROM live_answers WHERE activity_id = ? AND run_no = ?`,
        activityId,
        runNo,
      )
      .one().n;
  }

  /** Re-marks every answer to [itemId] in this run against a new key (a quick question's key set later). */
  regradeAnswers(activityId: string, itemId: string, runNo: number, grade: (answerJson: string) => number | null): void {
    const rows = this.sql
      .exec<{ respondent_key: string; answer_json: string }>(
        `SELECT respondent_key, answer_json FROM live_answers WHERE activity_id = ? AND run_no = ? AND item_id = ?`,
        activityId,
        runNo,
        itemId,
      )
      .toArray();
    for (const r of rows) {
      this.sql.exec(
        `UPDATE live_answers SET is_correct = ?1 WHERE activity_id = ?2 AND run_no = ?3 AND respondent_key = ?4 AND item_id = ?5 AND is_correct IS NOT ?1`,
        grade(r.answer_json),
        activityId,
        runNo,
        r.respondent_key,
        itemId,
      );
    }
  }

  answersPage(
    activityId: string,
    runNo: number,
    itemId: string | null,
    after: { at: number; id: string } | null,
    limit: number,
  ): AnswerRow[] {
    return this.sql
      .exec<AnswerRow>(
        `SELECT * FROM live_answers WHERE activity_id = ?1 AND run_no = ?2 AND (?3 IS NULL OR item_id = ?3)
           AND (?4 IS NULL OR submitted_at > ?4 OR (submitted_at = ?4 AND id > ?5)) ORDER BY submitted_at, id LIMIT ?6`,
        activityId,
        runNo,
        itemId,
        after?.at ?? null,
        after?.id ?? null,
        limit,
      )
      .toArray();
  }

  submissionsAfter(activityId: string, cursor: number, limit: number): SubmissionRow[] {
    return this.sql
      .exec<SubmissionRow>(
        `SELECT * FROM live_submissions WHERE activity_id = ? AND lseq > ? ORDER BY lseq LIMIT ?`,
        activityId,
        cursor,
        limit,
      )
      .toArray();
  }

  answersAfter(activityId: string, cursor: number, limit: number): AnswerRow[] {
    return this.sql
      .exec<AnswerRow>(`SELECT * FROM live_answers WHERE activity_id = ? AND lseq > ? ORDER BY lseq LIMIT ?`, activityId, cursor, limit)
      .toArray();
  }

  upsertSubmission(r: SubmissionRow): void {
    this.upsert('live_submissions', r, ['activity_id', 'run_no', 'respondent_key']);
  }

  upsertAnswer(r: AnswerRow): void {
    this.upsert('live_answers', r, ['activity_id', 'run_no', 'respondent_key', 'item_id']);
  }

  activityTotals(activityId: string): { count: number; revSum: number; subCount: number } {
    const a = this.sql
      .exec<{ n: number; s: number }>(
        `SELECT COUNT(*) AS n, COALESCE(SUM(rev), 0) AS s FROM live_answers WHERE activity_id = ?`,
        activityId,
      )
      .one();
    const b = this.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM live_submissions WHERE activity_id = ?`, activityId).one();
    return { count: a.n, revSum: a.s, subCount: b.n };
  }

  private upsert(table: string, r: Record<string, SqlStorageValue>, key: string[]): void {
    const keys = Object.keys(r);
    this.sql.exec(
      `INSERT INTO ${table} (${keys.join(', ')}) VALUES (${keys.map(() => '?').join(', ')})
       ON CONFLICT (${key.join(', ')}) DO UPDATE SET ${keys
         .filter((k) => !key.includes(k))
         .map((k) => `${k} = excluded.${k}`)
         .join(', ')}`,
      ...keys.map((k) => r[k] ?? null),
    );
  }

  // T-EXAM-14 individual windows
  /** Papers opened and not handed in, with when they were opened. */
  papersInProgress(activityId: string, runNo: number): { user_id: string; started_at: number | null }[] {
    return this.sql
      .exec<{ user_id: string; started_at: number | null }>(
        `SELECT user_id, started_at FROM live_submissions WHERE activity_id = ? AND run_no = ? AND status = 'in_progress'`,
        activityId,
        runNo,
      )
      .toArray();
  }

  examWindows(activityId: string, runNo: number): ExamWindowRow[] {
    return this.sql
      .exec<ExamWindowRow>(`SELECT * FROM live_exam_windows WHERE activity_id = ? AND run_no = ?`, activityId, runNo)
      .toArray();
  }

  /** Replace the unit's windows with `rows` (the Worker always sends the run's full set). */
  replaceExamWindows(activityId: string, rows: readonly ExamWindowRow[]): void {
    // Only the differences are written (every written row counts): a change is usually one student's, the set comes whole.
    const held = new Map(
      this.sql
        .exec<Record<string, SqlStorageValue>>(`SELECT * FROM live_exam_windows WHERE activity_id = ?`, activityId)
        .toArray()
        .map((r) => [r.user_id as string, r]),
    );
    const keep = new Set(rows.map((r) => r.user_id));
    for (const userId of held.keys())
      if (!keep.has(userId)) this.sql.exec(`DELETE FROM live_exam_windows WHERE activity_id = ? AND user_id = ?`, activityId, userId);
    for (const r of rows) {
      const old = held.get(r.user_id);
      if (old === undefined || Object.entries(r).some(([k, v]) => old[k] !== v))
        this.upsert('live_exam_windows', { ...r }, ['activity_id', 'user_id']);
    }
  }

  // idempotency: kept as long as the unit's data (deleteUnit), which is IDEMPOTENCY_TTL after it closed. No sweep of its own.
  // A check-in and the first request of an answer are in their own row instead (requestJson).
  idem(userId: string, key: string): AcceptedRequest | null {
    return (
      this.sql
        .exec<AcceptedRequest>(`SELECT hash, response_json, unit_id FROM idem WHERE user_id = ? AND key = ?`, userId, key)
        .toArray()[0] ?? null
    );
  }

  putIdem(userId: string, key: string, unitId: string, hash: string, response: unknown, expiresAt: number): void {
    this.sql.exec(
      `INSERT OR REPLACE INTO idem (user_id, key, unit_id, hash, response_json, expires_at) VALUES (?, ?, ?, ?, ?, ?)`,
      userId,
      key,
      unitId,
      hash,
      JSON.stringify(response),
      expiresAt,
    );
  }

  // outbox
  enqueueOutbox(unitId: string, kind: UnitKind, target: string, allowedFrom: string[], fields: Record<string, unknown>, at: number): void {
    this.sql.exec(
      `INSERT INTO status_outbox (unit_id, kind, target, allowed_from, fields_json, next_at) VALUES (?, ?, ?, ?, ?, ?)`,
      unitId,
      kind,
      target,
      JSON.stringify(allowedFrom),
      JSON.stringify(fields),
      at,
    );
  }

  outbox(): OutboxRow[] {
    return this.sql.exec<OutboxRow>(`SELECT * FROM status_outbox ORDER BY id`).toArray();
  }

  deleteOutbox(id: number): void {
    this.sql.exec(`DELETE FROM status_outbox WHERE id = ?`, id);
  }

  deferOutbox(id: number, attempts: number, nextAt: number): void {
    this.sql.exec(`UPDATE status_outbox SET attempts = ?, next_at = ? WHERE id = ?`, attempts, nextAt, id);
  }

  // events ring buffer
  /**
   * Two rings: broadcast events (the newest `keep`) and personal `user:*` events (the newest `keepUser`); they never evict
   * each other. A full ring moves its oldest row to the new event: one row written and two read, where an insert and a
   * trim wrote two and read the whole ring. The row remembers the seq it dropped (`evicted`, see userEvictedSeq). A ring
   * that has dropped something stays at the size it has; a larger buffer applies from the next schema change.
   */
  appendEvent(seq: number, type: string, audience: string, data: unknown, ts: number, keep: number, keepUser = keep): void {
    const ring = audience.startsWith('user:') ? PERSONAL_RING : BROADCAST_RING;
    const row = [seq, type, audience, JSON.stringify(data), ts];
    const held = this.ringRows.get(ring) ?? this.countRing(ring);
    if (held >= (ring === PERSONAL_RING ? keepUser : keep)) {
      const moved = this.sql.exec(
        `UPDATE events SET seq = ?, type = ?, audience = ?, data_json = ?, ts = ?, evicted = seq
          WHERE ring = ? AND seq = (SELECT MIN(seq) FROM events WHERE ring = ?)`,
        ...row,
        ring,
        ring,
      );
      if (moved.rowsWritten > 0) return;
    }
    this.sql.exec(`INSERT INTO events (seq, type, audience, data_json, ts, ring) VALUES (?, ?, ?, ?, ?, ?)`, ...row, ring);
    this.ringRows.set(ring, held + 1);
  }

  private countRing(ring: number): number {
    const held =
      this.ringEvicted(ring) > 0
        ? Number.POSITIVE_INFINITY
        : this.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM events WHERE ring = ?`, ring).one().n;
    this.ringRows.set(ring, held);
    return held;
  }

  /** Highest seq a ring has dropped (0 = none): the newest row took the place of the last one to go. */
  private ringEvicted(ring: number): number {
    return (
      this.sql.exec<{ evicted: number }>(`SELECT evicted FROM events WHERE ring = ? ORDER BY seq DESC LIMIT 1`, ring).toArray()[0]
        ?.evicted ?? 0
    );
  }

  /** Highest seq of a personal event that can no longer be replayed (0 = none). */
  userEvictedSeq(): number {
    return Math.max(this.ringEvicted(PERSONAL_RING), Number(this.meta(EVICTED_SEQ) ?? '0'));
  }

  /** Both rings in seq order (a client drops what is not newer than the last one it saw). */
  eventsAfter(seq: number): { seq: number; type: string; audience: string; data_json: string; ts: number }[] {
    return this.sql
      .exec<{ seq: number; type: string; audience: string; data_json: string; ts: number }>(
        `SELECT * FROM events WHERE ring IN (${BROADCAST_RING}, ${PERSONAL_RING}) AND seq > ?`,
        seq,
      )
      .toArray()
      .sort((a, b) => a.seq - b.seq);
  }

  /**
   * Newest event seq ever stored (meta holds the reserved ceiling, which runs ahead of it): after a schema change emptied
   * the rings, the newest one dropped, so a client that has it is up to date and an older one is not.
   */
  lastEventSeq(): number {
    const { s } = this.sql
      .exec<{ s: number | null }>(
        `SELECT MAX(s) AS s FROM (SELECT MAX(seq) AS s FROM events WHERE ring = ${BROADCAST_RING}
          UNION ALL SELECT MAX(seq) FROM events WHERE ring = ${PERSONAL_RING})`,
      )
      .one();
    return Math.max(s ?? 0, Number(this.meta(EVICTED_SEQ) ?? '0'));
  }

  oldestEventSeq(): number | null {
    return this.sql.exec<{ s: number | null }>(`SELECT MIN(seq) AS s FROM events WHERE ring = ${BROADCAST_RING}`).one().s;
  }
}
