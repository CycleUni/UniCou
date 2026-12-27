/** Two writes at the same moment, one of them held at a chosen row: what they do to each other does not depend on timing. */
import { env } from 'cloudflare:workers';
import postgres from 'postgres';
import { d1 } from '../pg';

/** Another request's transaction, held open. */
export async function transaction() {
  const sql = postgres(env.UNICOU_DB.connectionString, { max: 1, fetch_types: false });
  await sql.unsafe('BEGIN');
  return {
    run: (query: string, params: (string | number)[] = []) => sql.unsafe(query, params),
    commit: async () => {
      await sql.unsafe('COMMIT');
      await sql.end();
    },
  };
}

/** Until some statement (`n` of them) waits for a lock another transaction holds. */
export async function blocked(n = 1) {
  for (let i = 0; i < 100; i++) {
    const row = await d1
      .prepare(`SELECT COUNT(*) AS n FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'`)
      .first<{ n: number }>();
    if ((row?.n ?? 0) >= n) return;
    await new Promise((r) => setTimeout(r, 50));
  }
  throw new Error('nothing waited');
}

/** By id; `course_members` are all of one user. */
export type ScoreRow = readonly ['activities' | 'responses' | 'submissions' | 'courses' | 'course_members', string];

/** A refused statement's SQLSTATE (40P01 = deadlock detected), also when drizzle wrapped the error. */
const sqlState = (e: unknown): string => {
  const { code, cause } = e as { code?: string; cause?: { code?: string } };
  return code ?? cause?.code ?? String(e);
};

/**
 * Another writer takes the first of `rows`; `act` comes to wait for it; then the other takes the rest. Were `act` already holding one
 * of them, the two would wait for each other and Postgres would end one: `other` or `act` is then '40P01'.
 */
export async function meet(rows: readonly ScoreRow[], act: () => Promise<unknown>) {
  const other = await transaction();
  // As a correction takes them: the answers FOR UPDATE, the rest as an UPDATE does.
  const take = ([table, id]: ScoreRow) =>
    other.run(
      `SELECT 1 FROM ${table} WHERE ${table === 'course_members' ? 'user_id' : 'id'} = $1 FOR ${table === 'responses' ? '' : 'NO KEY '}UPDATE`,
      [id],
    );
  let acted: Promise<unknown> = Promise.resolve();
  let taken: unknown = 'took all';
  try {
    const [first, ...rest] = rows;
    if (first === undefined) throw new Error('no rows');
    if ((await take(first)).length === 0) throw new Error(`no such row: ${first.join(' ')}`);
    acted = act().catch(sqlState);
    await blocked();
    for (const row of rest) await take(row);
  } catch (e) {
    taken = sqlState(e);
  } finally {
    await other.commit();
  }
  return { other: taken, act: await acted };
}
