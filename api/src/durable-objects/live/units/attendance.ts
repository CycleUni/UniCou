/**
 * Attendance unit ↔ D1 (SDD §10.3.4, §10.3.5, §10.3.8). Only `records` is flushed; rows with rev ≥ 1
 * overwrite the class-wide `absent` (rev 0) defaults created with the attendance session.
 */
import { and, eq, exists, inArray, isNull, sql } from 'drizzle-orm';
import { attendanceRecords, attendanceSessions, courses, type Database } from '../../../db';
import { inList, jsonCol, jsonRows } from '../../../lib/sql';
import type { CheckinRow, Store, UnitRow } from '../store';
import type { FlushRow, RunStmt, Stmt, UnitAdapter } from './adapter';

export const ATTENDANCE_STEPS = ['records'] as const;

export { statusRank } from './adapter';

type AttStatus = typeof attendanceSessions.$inferSelect.status;
type AttCloseReason = typeof attendanceSessions.$inferSelect.closeReason;

/** scheduled → open (synchronous part of opening; SDD §10.3.6). */
export function openStmt(
  db: Database,
  id: string,
  f: {
    openedAt: number;
    closesAt: number;
    radiusM: number;
    center: { lat: number; lng: number; accuracy_m: number } | null;
    classSessionId: string | null;
  },
) {
  return db
    .update(attendanceSessions)
    .set({
      status: 'open',
      openedAt: f.openedAt,
      closesAt: f.closesAt,
      radiusM: f.radiusM,
      centerLat: f.center?.lat ?? null,
      centerLng: f.center?.lng ?? null,
      centerAccuracyM: f.center?.accuracy_m ?? null,
      classSessionId: sql`COALESCE(${f.classSessionId}, ${attendanceSessions.classSessionId})`,
      statusChangedAt: f.openedAt,
    })
    .where(and(eq(attendanceSessions.id, id), eq(attendanceSessions.status, 'scheduled'), isNull(attendanceSessions.deletedAt)));
}

/** Outbox write-back: never moves D1 backwards, never writes `closed` (only verify does). */
export function statusStmt(
  db: Database,
  id: string,
  target: string,
  allowedFrom: string[],
  fields: Record<string, unknown>,
  now: number,
): RunStmt {
  const has = (k: string) => Object.keys(fields).includes(k);
  return db
    .update(attendanceSessions)
    .set({
      status: target as AttStatus,
      statusChangedAt: now,
      ...(has('close_reason') ? { closeReason: (fields.close_reason ?? null) as AttCloseReason } : {}),
      ...(has('closed_at') ? { closedAt: (fields.closed_at ?? null) as number | null } : {}),
    })
    .where(and(eq(attendanceSessions.id, id), inList(attendanceSessions.status, allowedFrom)));
}

export async function d1Status(db: Database, id: string): Promise<{ status: string; flushed_at: number | null } | null> {
  const [row] = await db
    .select({ status: attendanceSessions.status, flushed_at: attendanceSessions.flushedAt })
    .from(attendanceSessions)
    .where(eq(attendanceSessions.id, id))
    .limit(1);
  return row ?? null;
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
  mock: r.mock_location,
});

/** One statement per chunk, fixed bindings (one JSON parameter), idempotent (`WHERE excluded.rev > rev`). */
export function flushChunkStmt(db: Database, attendanceId: string, rows: readonly CheckinRow[]): Stmt {
  const json = JSON.stringify(rows.map(toJson));
  // insert().select(sql) lists every column in table order. `WHERE true` keeps SQLite from reading ON CONFLICT as a join.
  return db
    .insert(attendanceRecords)
    .select(
      sql`SELECT ${attendanceId}, ${jsonCol('j', 'uid')}, ${jsonCol('j', 'st')}, ${jsonCol('j', 'lt')}, ${jsonCol('j', 'at')},
                 ${jsonCol('j', 'src')}, ${jsonCol('j', 'lat')}, ${jsonCol('j', 'lng')}, ${jsonCol('j', 'acc')},
                 ${jsonCol('j', 'dist')}, ${jsonCol('j', 'flag')}, ${jsonCol('j', 'dev')}, ${jsonCol('j', 'by')},
                 ${jsonCol('j', 'upd')}, ${jsonCol('j', 'rev')}, ${jsonCol('j', 'mock')}
            FROM ${jsonRows(json, 'j', ['acc', 'at', 'by', 'dev', 'dist', 'flag', 'lat', 'lng', 'lt', 'mock', 'rev', 'src', 'st', 'uid', 'upd'])} WHERE true`,
    )
    .onConflictDoUpdate({
      target: [attendanceRecords.attendanceId, attendanceRecords.userId],
      set: {
        status: sql`excluded.status`,
        leaveType: sql`excluded.leave_type`,
        checkedInAt: sql`excluded.checked_in_at`,
        source: sql`excluded.source`,
        lat: sql`excluded.lat`,
        lng: sql`excluded.lng`,
        accuracyM: sql`excluded.accuracy_m`,
        distanceM: sql`excluded.distance_m`,
        gpsFlag: sql`excluded.gps_flag`,
        deviceId: sql`excluded.device_id`,
        updatedBy: sql`excluded.updated_by`,
        updatedAt: sql`excluded.updated_at`,
        rev: sql`excluded.rev`,
        mockLocation: sql`excluded.mock_location`,
      },
      setWhere: sql`excluded.rev > ${attendanceRecords.rev}`,
    });
}

/**
 * Verification IS the `closed` transition: it only applies when D1's count and rev sum of rev ≥ 1 rows
 * equal the sealed values. The stats_rev bump in the same batch only fires if it applied.
 */
export function verifyStmts(db: Database, unit: UnitRow, courseId: string, now: number): Stmt[] {
  const live = and(eq(attendanceRecords.attendanceId, unit.unit_id), sql`${attendanceRecords.rev} >= 1`);
  return [
    db
      .update(attendanceSessions)
      .set({
        status: 'closed',
        closedAt: unit.effective_end_at,
        flushedAt: now,
        statusChangedAt: now,
        recordCount: sql`${unit.sealed_count}`,
        closeReason: sql`COALESCE(${attendanceSessions.closeReason}, ${unit.close_reason})`,
      })
      .where(
        and(
          eq(attendanceSessions.id, unit.unit_id),
          inArray(attendanceSessions.status, ['closing', 'flushing', 'flush_failed']),
          sql`(SELECT COUNT(*) FROM ${attendanceRecords} WHERE ${live}) = ${unit.sealed_count}`,
          sql`(SELECT COALESCE(SUM(${attendanceRecords.rev}), 0) FROM ${attendanceRecords} WHERE ${live}) = ${unit.sealed_rev_sum}`,
        ),
      ),
    db
      .update(courses)
      .set({ statsRev: sql`${courses.statsRev} + 1` })
      .where(
        and(
          eq(courses.id, courseId),
          exists(
            db
              .select({ one: sql`1` })
              .from(attendanceSessions)
              .where(
                and(
                  eq(attendanceSessions.id, unit.unit_id),
                  eq(attendanceSessions.status, 'closed'),
                  eq(attendanceSessions.flushedAt, now),
                ),
              ),
          ),
        ),
      ),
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
