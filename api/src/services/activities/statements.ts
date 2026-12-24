/** Small helpers for sending fewer statements: an optional part of a merged read, and independent writes in one statement. */
import { sql, type SQLWrapper } from 'drizzle-orm';
import { raw, rowsOf, runBatch, type Database, type Statement } from '../../db';
import type { Read } from '../../db/read';

/** The part of a merged read this request does not need: sends nothing and answers [value]. */
export const nothing = <T>(value: T): Read<T> => ({ statements: [], of: () => value });

/**
 * Several writes as ONE statement: `WITH w0 AS (…), w1 AS (…) SELECT 1`. A single statement is atomic by itself, so it needs no
 * BEGIN and COMMIT, each of which counts toward Hyperdrive's daily query allowance like any other statement.
 *
 * Only for writes that need nothing from each other: they all see the rows as they were before the statement, their order is
 * not defined, and no two may touch the same row. Foreign keys between rows they insert are fine (checked at the end of the
 * statement). Row counts are not reported; `writeCounted` reports the first write's.
 */
export async function writeTogether(db: Database, writes: readonly Statement[]): Promise<void> {
  await runBatch(db, [raw(sql`WITH ${ctes(writes)} SELECT 1`)]);
}

/** `writeTogether` that answers how many rows the first write (which must have a `.returning()`) wrote. */
export async function writeCounted(db: Database, first: Statement, also: readonly Statement[]): Promise<number> {
  const [row] = await rowsOf<{ n: number }>(db, sql`WITH ${ctes([first, ...also])} SELECT count(*)::int AS n FROM w0`);
  return row?.n ?? 0;
}

/** For the `also` writes of `writeCounted`: true when the first write wrote something. Then it alone decides, whatever others do. */
export const firstApplied = sql`EXISTS (SELECT 1 FROM w0)`;

// A drizzle builder inside sql`…` renders its statement in parentheses.
const ctes = (writes: readonly Statement[]) =>
  sql.join(
    writes.map((w, i) => sql`${sql.identifier(`w${i}`)} AS ${w as unknown as SQLWrapper}`),
    sql`, `,
  );
