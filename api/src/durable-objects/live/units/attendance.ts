/**
 * Attendance unit ↔ D1 (SDD §10.3.4, §10.3.5, §10.3.8). Only `records` is flushed; rows with rev ≥ 1
 * overwrite the class-wide `absent` (rev 0) defaults created with the attendance session.
 */
import type { CheckinRow, Store, UnitRow } from '../store';
import type { FlushRow, UnitAdapter } from './adapter';

export const ATTENDANCE_STEPS = ['records'] as const;

export { statusRank } from './adapter';

/** scheduled → open (synchronous part of opening; SDD §10.3.6). */
export function openStmt(
  db: D1Database,
  id: string,
  f: {
    openedAt: number;
    closesAt: number;
    radiusM: number;
    center: { lat: number; lng: number; accuracy_m: number } | null;
    classSessionId: string | null;
  },
): D1PreparedStatement {
  return db
    .prepare(
      `UPDATE attendance_sessions SET status = 'open', opened_at = ?, closes_at = ?, radius_m = ?, center_lat = ?, center_lng = ?, center_accuracy_m = ?,
              class_session_id = COALESCE(?, class_session_id), status_changed_at = ?
        WHERE id = ? AND status = 'scheduled' AND deleted_at IS NULL`,
    )
    .bind(
      f.openedAt,
      f.closesAt,
      f.radiusM,
      f.center?.lat ?? null,
      f.center?.lng ?? null,
      f.center?.accuracy_m ?? null,
      f.classSessionId,
      f.openedAt,
      id,
    );
}

/** Outbox write-back: never moves D1 backwards, never writes `closed` (only verify does). */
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
      `UPDATE attendance_sessions SET status = ?, status_changed_at = ?${extra.map((k) => `, ${k} = ?`).join('')}
        WHERE id = ? AND status IN (SELECT value FROM json_each(?))`,
    )
    .bind(target, now, ...extra.map((k) => fields[k] ?? null), id, JSON.stringify(allowedFrom));
}

export async function d1Status(db: D1Database, id: string): Promise<{ status: string; flushed_at: number | null } | null> {
  return db.prepare(`SELECT status, flushed_at FROM attendance_sessions WHERE id = ?`).bind(id).first();
}

const toJson = (r: CheckinRow) => ({
  uid: r.user_id,
  st: r.status,
  lt: r.leave_type,
  at: r.checked_in_at,
  src: r.source,
  lat: r.lat,
  lng: r.lng,
  acc: r.accuracy_m,
  dist: r.distance_m,
  flag: r.gps_flag,
  dev: r.device_id,
  by: r.updated_by,
  upd: r.updated_at,
  rev: r.rev,
});

/** One statement per chunk, fixed bindings, idempotent (`WHERE excluded.rev > rev`). */
export function flushChunkStmt(db: D1Database, attendanceId: string, rows: readonly CheckinRow[]): D1PreparedStatement {
  return db
    .prepare(
      `INSERT INTO attendance_records (attendance_id, user_id, status, leave_type, checked_in_at, source, lat, lng, accuracy_m, distance_m, gps_flag, device_id, updated_by, updated_at, rev)
       SELECT ?1, json_extract(j.value, '$.uid'), json_extract(j.value, '$.st'), json_extract(j.value, '$.lt'), json_extract(j.value, '$.at'),
              json_extract(j.value, '$.src'), json_extract(j.value, '$.lat'), json_extract(j.value, '$.lng'), json_extract(j.value, '$.acc'),
              json_extract(j.value, '$.dist'), json_extract(j.value, '$.flag'), json_extract(j.value, '$.dev'), json_extract(j.value, '$.by'),
              json_extract(j.value, '$.upd'), json_extract(j.value, '$.rev')
         FROM json_each(?2) AS j WHERE true
       ON CONFLICT (attendance_id, user_id) DO UPDATE SET
         status = excluded.status, leave_type = excluded.leave_type, checked_in_at = excluded.checked_in_at, source = excluded.source,
         lat = excluded.lat, lng = excluded.lng, accuracy_m = excluded.accuracy_m, distance_m = excluded.distance_m, gps_flag = excluded.gps_flag,
         device_id = excluded.device_id, updated_by = excluded.updated_by, updated_at = excluded.updated_at, rev = excluded.rev
       WHERE excluded.rev > attendance_records.rev`,
    )
    .bind(attendanceId, JSON.stringify(rows.map(toJson)));
}

/**
 * Verification IS the `closed` transition: it only applies when D1's count and rev sum of rev ≥ 1 rows
 * equal the sealed values. The stats_rev bump in the same batch only fires if it applied.
 */
export function verifyStmts(db: D1Database, unit: UnitRow, courseId: string, now: number): D1PreparedStatement[] {
  return [
    db
      .prepare(
        `UPDATE attendance_sessions SET status = 'closed', closed_at = ?1, flushed_at = ?2, status_changed_at = ?2, record_count = ?3, close_reason = COALESCE(close_reason, ?4)
          WHERE id = ?5 AND status IN ('closing', 'flushing', 'flush_failed')
            AND (SELECT COUNT(*) FROM attendance_records WHERE attendance_id = ?5 AND rev >= 1) = ?3
            AND (SELECT COALESCE(SUM(rev), 0) FROM attendance_records WHERE attendance_id = ?5 AND rev >= 1) = ?6`,
      )
      .bind(unit.effective_end_at, now, unit.sealed_count, unit.close_reason, unit.unit_id, unit.sealed_rev_sum),
    db
      .prepare(
        `UPDATE courses SET stats_rev = stats_rev + 1 WHERE id = ? AND EXISTS (SELECT 1 FROM attendance_sessions WHERE id = ? AND status = 'closed' AND flushed_at = ?)`,
      )
      .bind(courseId, unit.unit_id, now),
  ];
}

export const attendanceAdapter: UnitAdapter = {
  steps: ATTENDANCE_STEPS,
  events: 'attendance',
  rows: (store: Store, unit: UnitRow, _step: string, cursor: number, limit: number) => store.checkinsAfter(unit.unit_id, cursor, limit),
  chunkStmt: (db, unit, _step, rows: readonly FlushRow[]) => flushChunkStmt(db, unit.unit_id, rows as readonly CheckinRow[]),
  totals: (store, unit) => ({ ...store.checkinTotals(unit.unit_id), subCount: 0 }),
  verifyStmts: (db, unit, courseId, now) => verifyStmts(db, unit, courseId, now),
  statusStmt: (db, id, target, allowed, fields, now) => statusStmt(db, id, target, allowed, fields, now),
  d1Status: (db, id) => d1Status(db, id),
  settledData: (unit) => ({ attendance_id: unit.unit_id, record_count: unit.sealed_count ?? 0 }),
};
