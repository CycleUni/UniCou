/** What the settle engine needs from a unit kind (attendance, activity). */
import { sql } from 'drizzle-orm';
import { courses, raw, type Database, type Statement } from '../../../db';
export { runBatch } from '../../../db';
import type { Store, UnitRow } from '../store';

export interface FlushRow {
  lseq: number;
}

/** A write statement that can go into a batch (`runBatch`). */
export type Stmt = Statement;
/** A write statement (the D1 version could also run on its own with `.run()`; awaiting it does that now). */
export type RunStmt = Stmt;

/**
 * [change] (a conditional UPDATE with a `.returning()`) and, only if it applied, the course's statistics version, in ONE
 * statement: atomic without the BEGIN and COMMIT a batch of two needs. `writtenRows` of its result is 1 exactly when the change
 * applied. A concurrent bump of the same course row only makes it wait: the uncorrelated EXISTS is evaluated once, before that row
 * is locked.
 */
export function withStatsBump(change: Statement, courseId: string): Statement {
  return raw(
    sql`WITH applied AS ${change}
        UPDATE ${courses} SET stats_rev = ${courses.statsRev} + 1 WHERE ${courses.id} = ${courseId} AND EXISTS (SELECT 1 FROM applied)`,
  );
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
