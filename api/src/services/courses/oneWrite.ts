/**
 * Several writes of one course action as ONE statement. Every statement counts toward the daily query allowance, and
 * `runBatch` sends n writes as BEGIN + n + COMMIT; a `WITH` holding the same writes is one statement and as atomic.
 *
 * Only for writes that need nothing from each other: all parts read the snapshot from before the statement, so none sees what
 * another wrote (use `wrote(i)` to depend on write i having hit a row), and no two may touch the same row. Anything that
 * must see an earlier write (seat order, moving claims aside, the roster import) stays a `runBatch`. Two requests at once count too:
 * in a batch, a row lock taken by an early statement made the later ones read what the other request had committed. Here nothing
 * does, so "delete the old rows, insert the new" without a unique key needs `first: lockCourse(…)`.
 */
import { sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import { raw, runBatch, type Database, type Statement } from '../../db';
import { versionsRead } from '../../lib/cache';
import { uuidv7 } from '../../lib/ids';
import { listTable } from '../../lib/sql';
import { now } from '../../lib/time';
import { type AuditEntry, auditSchool } from '../admin/audit';

/** True (in SQL) when the i-th write of the same `oneWrite` hit at least one row. */
export const wrote = (i: number): SQL => sql.raw(`EXISTS (SELECT 1 FROM w${Math.trunc(i)})`);

/**
 * `auditInsert`, only when `when` holds: the row of a write that may turn out to change nothing. `details`: JSON text made in SQL,
 * when it holds what the write itself decided.
 */
export function auditWhen(e: AuditEntry, when: SQL, details?: SQL): SQL {
  return sql`INSERT INTO audit_events (id, actor_id, course_id, school_id, action, target_type, target_id, details_json, ip, ua, created_at)
    SELECT ${uuidv7()}, ${e.actorId}, ${e.courseId ?? null}, ${auditSchool(e)}, ${e.action}, ${e.targetType ?? null}, ${e.targetId ?? null},
           ${details ?? (e.details ? JSON.stringify(e.details) : null)}, ${e.ip ?? null}, ${e.ua?.slice(0, 200) ?? null}, ${now()} WHERE ${when}`;
}

export interface OneWriteOptions {
  /**
   * Sent before it in the same transaction, each a statement of its own: a lock (the writes then read what it waited for), or a
   * write the others must see.
   */
  first?: Statement | readonly Statement[];
  /** Expressions that raise when a limit is exceeded, which rolls everything back (`capacityCheck`, `staffCheck`). */
  checks?: readonly SQL[];
  /** Cache namespaces (lib/cache.ts) whose version goes up with the write. */
  bump?: readonly string[];
  /** More of them, as a SELECT of one distinct text column. */
  bumpSelect?: SQL;
  /** Bump only when this holds, e.g. `wrote(0)`. */
  bumpWhen?: SQL;
}

/** Runs `writes` (inserts, updates, deletes without RETURNING) together; the number of rows each wrote, in order. */
export async function oneWrite(db: Database, writes: readonly SQLWrapper[], o: OneWriteOptions = {}): Promise<number[]> {
  return (await send(db, writes, sql`1`, o)).counts;
}

/**
 * `oneWrite` whose first write returns one row: `returning` is its column list (plain names), which the other writes can read
 * from `w0`. Undefined when it hit nothing. The row comes back through JSON: only for columns of text and numbers.
 */
export async function oneWriteRow<T>(
  db: Database,
  writes: readonly SQLWrapper[],
  returning: SQL,
  o: OneWriteOptions = {},
): Promise<T | undefined> {
  return ((await send(db, writes, returning, o, 'row')).row ?? undefined) as T | undefined;
}

/** `oneWriteRow` for a first write that may hit several rows: all of them, and the results of the `first` statements, in order. */
export async function oneWriteRows(
  db: Database,
  writes: readonly SQLWrapper[],
  returning: SQL,
  o: OneWriteOptions = {},
): Promise<{ rows: readonly unknown[]; first: readonly unknown[] }> {
  const sent = await send(db, writes, returning, o, 'rows');
  return { rows: (sent.row ?? []) as unknown[], first: sent.first };
}

async function send(db: Database, writes: readonly SQLWrapper[], returning: SQL, o: OneWriteOptions, back?: 'row' | 'rows') {
  const parts = writes.map((w, i) => sql`${sql.raw(`w${i}`)} AS (${w.getSQL()} RETURNING ${i === 0 ? returning : sql`1`})`);
  const outs = writes.map((_, i) => sql.raw(`(SELECT COUNT(*) FROM w${i}) AS n${i}`));
  if (back === 'row') outs.push(sql`(SELECT row_to_json(w0) FROM w0 LIMIT 1)::text AS first_row`);
  if (back === 'rows') outs.push(sql`(SELECT json_agg(w0) FROM w0)::text AS first_row`);
  const namespaces = [
    ...(o.bump !== undefined && o.bump.length > 0 ? [sql`SELECT value FROM ${listTable([...new Set(o.bump)])}`] : []),
    ...(o.bumpSelect !== undefined ? [o.bumpSelect] : []),
  ];
  if (namespaces.length > 0) {
    // In one order for every writer, so two bumps of the same members never wait for each other in a circle.
    parts.push(sql`bumped AS (
      INSERT INTO cache_versions (ns, version) SELECT x.ns, 1 FROM (${sql.join(namespaces, sql` UNION `)}) AS x(ns) WHERE ${o.bumpWhen ?? sql`TRUE`} ORDER BY x.ns
      ON CONFLICT (ns) DO UPDATE SET version = cache_versions.version + 1 RETURNING ns, version)`);
    outs.push(sql`(SELECT json_agg(json_build_array(ns, version)) FROM bumped)::text AS versions`);
  }
  (o.checks ?? []).forEach((c, i) => outs.push(sql`${c} AS ${sql.raw(`c${i}`)}`));
  const statement = raw(sql`WITH ${sql.join(parts, sql`, `)} SELECT ${sql.join(outs, sql`, `)}`);
  const first = o.first === undefined ? [] : Array.isArray(o.first) ? (o.first as readonly Statement[]) : [o.first as Statement];
  const results = await runBatch(db, [...first, statement]);
  const [row] = results.at(-1) as Record<string, unknown>[];
  const versions = JSON.parse((row?.versions as string | null | undefined) ?? '[]') as [string, number][];
  // This isolate remembers versions for a while: it takes the new ones at once.
  if (versions.length > 0)
    versionsRead(
      db,
      versions.map(([ns]) => ns),
    ).of([versions.map(([ns, version]) => ({ ns, version }))]);
  return {
    counts: writes.map((_, i) => Number(row?.[`n${i}`] ?? 0)),
    first: results.slice(0, -1),
    row: JSON.parse((row?.first_row as string | null | undefined) ?? 'null') as unknown,
  };
}
