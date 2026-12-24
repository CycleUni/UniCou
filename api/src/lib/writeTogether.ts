/**
 * Independent writes of one action as ONE statement: every write but the last becomes a data-modifying CTE. All or nothing like
 * `runBatch`, without its BEGIN and COMMIT, which count toward the daily query allowance too.
 *
 * Only for writes that need nothing from each other: they all see the database as it was before the statement, in no particular
 * order, and no two of them may touch the same row (Postgres would apply only one). Foreign keys are checked at the end.
 */
import { sql, type SQL } from 'drizzle-orm';
import type { Database, Statement } from '../db';

/** An insert, update or delete built with drizzle, not yet awaited. */
export type Write = Statement & { getSQL(): SQL };

/** The result is the last write's (`writtenRows` reads its count). */
export async function writeTogether(db: Database, writes: readonly [Write, ...Write[]]): Promise<unknown> {
  const last = writes[writes.length - 1] as Write;
  if (writes.length === 1) return db.execute(last.getSQL());
  // drizzle puts the parentheses around a builder used inside sql``.
  const ctes = writes.slice(0, -1).map((w, i) => sql`${sql.raw(`w${i}`)} AS ${w}`);
  return db.execute(sql`WITH ${sql.join(ctes, sql`, `)} ${last.getSQL()}`);
}
