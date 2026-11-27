/** What the settle engine needs from a unit kind (attendance, activity). */
import type { BatchItem } from 'drizzle-orm/batch';
import type { Database } from '../../../db';
import type { Store, UnitRow } from '../store';

export interface FlushRow {
  lseq: number;
}

/** A write statement that can go into a D1 batch (`db.batch`). */
export type Stmt = BatchItem<'sqlite'>;
/** A write statement that may also run on its own (`.run()` → D1Result). */
export type RunStmt = Stmt & { run(): Promise<D1Result> };

/**
 * One atomic D1 batch of write statements (no RETURNING), typed as D1 results. Same transaction and
 * failure semantics as `D1Database.batch`; an empty list sends nothing.
 */
export async function runBatch(db: Database, stmts: readonly Stmt[]): Promise<D1Result[]> {
  if (stmts.length === 0) return [];
  return (await db.batch(stmts as [Stmt, ...Stmt[]])) as D1Result[];
}

export interface UnitAdapter {
  /** Flush steps in foreign-key order; `verify` always follows. */
  readonly steps: readonly string[];
  /** Event name prefix: `attendance.closed`, `activity.settled`, … */
  readonly events: 'attendance' | 'activity';
  rows(store: Store, unit: UnitRow, step: string, cursor: number, limit: number): FlushRow[];
  chunkStmt(db: Database, unit: UnitRow, step: string, rows: readonly FlushRow[]): Stmt;
  totals(store: Store, unit: UnitRow): { count: number; revSum: number; subCount: number };
  verifyStmts(db: Database, unit: UnitRow, courseId: string, now: number): Stmt[];
  statusStmt(db: Database, id: string, target: string, allowedFrom: string[], fields: Record<string, unknown>, now: number): RunStmt;
  d1Status(db: Database, id: string): Promise<{ status: string; flushed_at: number | null } | null>;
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
