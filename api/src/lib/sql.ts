/**
 * SQL fragments (SDD §12.3, 承襲 UniBooks). D1 caps a statement at 100 bound parameters, so list
 * predicates bind ONE JSON array and expand it with json_each.
 */
import { getTableName, sql, type AnyColumn, type SQL, type SQLWrapper } from 'drizzle-orm';

/** `col IN (…values)` with a single bound parameter. An empty list matches nothing. */
export function inList(column: SQLWrapper, values: readonly (string | number)[]): SQL {
  if (values.length === 0) return sql`0`;
  return sql`${column} IN (SELECT value FROM json_each(${JSON.stringify(values)}))`;
}

/** A FROM item with one row per list value, in a column named `value`, from a single bound parameter (INSERT … SELECT). */
export function listTable(values: readonly (string | number)[]): SQL {
  return sql`json_each(${JSON.stringify(values)})`;
}

/** `col NOT IN (…values)`; an empty list matches everything. */
export function notInList(column: SQLWrapper, values: readonly (string | number)[]): SQL {
  if (values.length === 0) return sql`1`;
  return sql`${column} NOT IN (SELECT value FROM json_each(${JSON.stringify(values)}))`;
}

/**
 * `"table"."column"`, for an outer column inside a correlated subquery used as a select field (承襲 UniBooks).
 * Drizzle leaves select fields of a single-table query unqualified, so `${t.id}` inside
 * `(SELECT … FROM other WHERE … = ${t.id})` renders `"id"` and SQLite binds it to the subquery's own table.
 */
export function outer(column: AnyColumn): SQL {
  return sql`${sql.identifier(getTableName(column.table))}.${sql.identifier(column.name)}`;
}

// ── JSON (SQLite JSON1) ───────────────────────────────────────────────────────────────────────────────────
// Every SQLite-specific JSON construct the D1 queries use goes through these helpers, so a move to Postgres
// (docs/database.md) rewrites this file instead of every query. The DO's own storage (durable-objects/live/
// store.ts) is not D1 and stays SQLite.

const PATH = /^[A-Za-z_][A-Za-z0-9_]*$/;
const ALIAS = /^[a-z]$/;

function checkPath(path: string): string {
  if (!PATH.test(path)) throw new Error(`invalid JSON path segment: ${path}`);
  return path;
}

function checkAlias(alias: string): string {
  if (!ALIAS.test(alias)) throw new Error(`invalid alias: ${alias}`);
  return alias;
}

/**
 * A bound JSON array as a row source: `FROM ${jsonRows(json)}` → `json_each(?) AS j`, one row per element.
 * Binds ONE parameter however long the list (D1's 100-parameter cap), e.g. for INSERT … SELECT.
 * Read the rows with jsonCol / jsonValue / jsonIndex using the same alias.
 */
export function jsonRows(json: string, alias = 'j'): SQL {
  return sql`json_each(${json}) AS ${sql.raw(checkAlias(alias))}`;
}

/**
 * A JSON array held in a column of the current row as a row source: `json_each(col) AS j` (one row per element), or the
 * array at `path` inside it: `json_each(col, '$.path') AS j`.
 */
export function jsonColumnRows(column: SQLWrapper, alias = 'j', path?: string): SQL {
  const at = path === undefined ? sql`` : sql.raw(`, '$.${checkPath(path)}'`);
  return sql`json_each(${column}${at}) AS ${sql.raw(checkAlias(alias))}`;
}

/** Field of the current jsonRows element: `json_extract(j.value, '$.path')`. */
export function jsonCol(alias: string, path: string): SQL {
  return sql.raw(`json_extract(${checkAlias(alias)}.value, '$.${checkPath(path)}')`);
}

/** The current jsonRows element itself (for an array of scalars). */
export function jsonValue(alias = 'j'): SQL {
  return sql.raw(`${checkAlias(alias)}.value`);
}

/** Zero-based position of the current jsonRows element. */
export function jsonIndex(alias = 'j'): SQL {
  return sql.raw(`${checkAlias(alias)}.key`);
}

/** Field of a JSON text column: `json_extract(col, '$.path')`. */
export function jsonField(column: SQLWrapper, path: string): SQL {
  return sql`json_extract(${column}, ${sql.raw(`'$.${checkPath(path)}'`)})`;
}

/** Whether the JSON array at `column.path` contains `value`. */
export function jsonArrayHas(column: SQLWrapper, path: string, value: unknown): SQL {
  return sql`EXISTS (SELECT 1 FROM json_each(${jsonField(column, path)}) o WHERE o.value = ${value})`;
}

/** Whether `column.path` holds a JSON string (not missing, null, a number…): `json_type(col, '$.path') = 'text'`. */
export function jsonIsText(column: SQLWrapper, path: string): SQL {
  return sql`json_type(${column}, ${sql.raw(`'$.${checkPath(path)}'`)}) = 'text'`;
}

/** Value under a computed key of a bound JSON object: `json_extract(?, '$."' || key || '"')`. */
export function jsonLookup(json: string, key: SQLWrapper): SQL {
  return sql`json_extract(${json}, '$."' || ${key} || '"')`;
}
