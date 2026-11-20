/** What the settle engine needs from a unit kind (attendance, activity). */
import type { Store, UnitRow } from '../store';

export interface FlushRow {
  lseq: number;
}

export interface UnitAdapter {
  /** Flush steps in foreign-key order; `verify` always follows. */
  readonly steps: readonly string[];
  /** Event name prefix: `attendance.closed`, `activity.settled`, … */
  readonly events: 'attendance' | 'activity';
  rows(store: Store, unit: UnitRow, step: string, cursor: number, limit: number): FlushRow[];
  chunkStmt(db: D1Database, unit: UnitRow, step: string, rows: readonly FlushRow[]): D1PreparedStatement;
  totals(store: Store, unit: UnitRow): { count: number; revSum: number; subCount: number };
  verifyStmts(db: D1Database, unit: UnitRow, courseId: string, now: number): D1PreparedStatement[];
  statusStmt(
    db: D1Database,
    id: string,
    target: string,
    allowedFrom: string[],
    fields: Record<string, unknown>,
    now: number,
  ): D1PreparedStatement;
  d1Status(db: D1Database, id: string): Promise<{ status: string; flushed_at: number | null } | null>;
  settledData(unit: UnitRow): Record<string, unknown>;
}

const RANK: Record<string, number> = {
  draft: -1,
  ready: 0,
  scheduled: 0,
  open: 1,
  closing: 2,
  flushing: 3,
  flush_failed: 4,
  closed: 5,
  cancelled: 6,
};
export const statusRank = (s: string): number => RANK[s] ?? -1;
