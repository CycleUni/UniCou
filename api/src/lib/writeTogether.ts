/**
 * Independent writes of one action as ONE statement: every write but the last becomes a data-modifying CTE. All or nothing like
 * `runBatch`, without its BEGIN and COMMIT, which count toward the daily query allowance too.
 *
 * Only for writes that need nothing from each other: they all see the database as it was before the statement, in no particular
 * order, and no two of them may touch the same row (Postgres would apply only one). Foreign keys are checked at the end.
 */
import { sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import { rowsOf, type Database, type Statement } from '../db';

/** The result is the last write's (`writtenRows` reads its count). */
export async function writeTogether(db: Database, writes: readonly Statement[]): Promise<unknown> {
  const last = (writes.at(-1) as unknown as { getSQL(): SQL }).getSQL();
  return writes.length === 1 ? db.execute(last) : db.execute(sql`WITH ${ctes(writes.slice(0, -1))} ${last}`);
}

/** `writeTogether` that answers how many rows the first write (which must have a `.returning()`) wrote. */
export async function writeCounted(db: Database, first: Statement, also: readonly Statement[]): Promise<number> {
  const [row] = await rowsOf<{ n: number }>(db, sql`WITH ${ctes([first, ...also])} SELECT count(*)::int AS n FROM w0`);
  return row?.n ?? 0;
}

/** For the `also` writes of `writeCounted`: true when the first write wrote something. Then it alone decides, whatever others do. */
export const firstApplied = sql`EXISTS (SELECT 1 FROM w0)`;

// drizzle puts the parentheses around a builder used inside sql``.
const ctes = (writes: readonly Statement[]) =>
  sql.join(
    writes.map((w, i) => sql`${sql.raw(`w${i}`)} AS ${w as unknown as SQLWrapper}`),
    sql`, `,
  );
