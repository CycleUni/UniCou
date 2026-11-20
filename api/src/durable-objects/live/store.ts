/**
 * CourseLive DO storage (SQLite storage API, SDD §8.4). Created idempotently on construction.
 * Everything needed to resume after eviction lives here — nothing load-bearing is kept in memory.
 */

export const SCHEMA = `
CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT NOT NULL);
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
  PRIMARY KEY (attendance_id, user_id)
);
CREATE INDEX IF NOT EXISTS ix_lc_lseq ON live_checkins (attendance_id, lseq);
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
);
CREATE INDEX IF NOT EXISTS ix_idem_exp ON idem (expires_at);
CREATE TABLE IF NOT EXISTS events (
  seq INTEGER PRIMARY KEY,
  type TEXT NOT NULL,
  audience TEXT NOT NULL,
  data_json TEXT NOT NULL,
  ts INTEGER NOT NULL
);
`;

export type UnitKind = 'attendance';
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

export class Store {
  constructor(private readonly sql: SqlStorage) {}

  init(): void {
    this.sql.exec(SCHEMA);
  }

  meta(k: string): string | null {
    const rows = this.sql.exec<{ v: string }>(`SELECT v FROM meta WHERE k = ?`, k).toArray();
    return rows[0]?.v ?? null;
  }

  setMeta(k: string, v: string): void {
    this.sql.exec(`INSERT INTO meta (k, v) VALUES (?, ?) ON CONFLICT (k) DO UPDATE SET v = excluded.v`, k, v);
  }

  /** Monotonic counter in meta (lseq, seq). */
  next(k: 'lseq' | 'seq'): number {
    const n = Number(this.meta(k) ?? '0') + 1;
    this.setMeta(k, String(n));
    return n;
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

  insertUnit(u: UnitRow): void {
    const keys = Object.keys(u);
    this.sql.exec(
      `INSERT INTO live_units (${keys.join(', ')}) VALUES (${keys.map(() => '?').join(', ')})`,
      ...keys.map((k) => (u as unknown as Record<string, SqlStorageValue>)[k] ?? null),
    );
  }

  deleteUnit(id: string): void {
    this.sql.exec(`DELETE FROM live_checkins WHERE attendance_id = ?`, id);
    this.sql.exec(`DELETE FROM idem WHERE unit_id = ?`, id);
    this.sql.exec(`DELETE FROM status_outbox WHERE unit_id = ?`, id);
    this.sql.exec(`DELETE FROM live_units WHERE unit_id = ?`, id);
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

  statusCounts(attendanceId: string): Record<string, number> {
    const rows = this.sql
      .exec<{ status: string; n: number }>(
        `SELECT status, COUNT(*) AS n FROM live_checkins WHERE attendance_id = ? GROUP BY status`,
        attendanceId,
      )
      .toArray();
    const flagged = this.sql
      .exec<{ n: number }>(`SELECT COUNT(*) AS n FROM live_checkins WHERE attendance_id = ? AND gps_flag = 'out_of_range'`, attendanceId)
      .one().n;
    return { ...Object.fromEntries(rows.map((r) => [r.status, r.n])), out_of_range: flagged };
  }

  // idempotency
  idem(userId: string, key: string): { hash: string; response_json: string; unit_id: string } | null {
    return (
      this.sql
        .exec<{ hash: string; response_json: string; unit_id: string }>(
          `SELECT hash, response_json, unit_id FROM idem WHERE user_id = ? AND key = ?`,
          userId,
          key,
        )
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

  expireIdem(now: number): void {
    this.sql.exec(`DELETE FROM idem WHERE expires_at <= ?`, now);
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
  appendEvent(seq: number, type: string, audience: string, data: unknown, ts: number, keep: number): void {
    this.sql.exec(
      `INSERT INTO events (seq, type, audience, data_json, ts) VALUES (?, ?, ?, ?, ?)`,
      seq,
      type,
      audience,
      JSON.stringify(data),
      ts,
    );
    this.sql.exec(`DELETE FROM events WHERE seq <= ?`, seq - keep);
  }

  eventsAfter(seq: number): { seq: number; type: string; audience: string; data_json: string; ts: number }[] {
    return this.sql
      .exec<{ seq: number; type: string; audience: string; data_json: string; ts: number }>(
        `SELECT * FROM events WHERE seq > ? ORDER BY seq`,
        seq,
      )
      .toArray();
  }

  oldestEventSeq(): number | null {
    return this.sql.exec<{ s: number | null }>(`SELECT MIN(seq) AS s FROM events`).one().s;
  }
}
