/**
 * SQL fragments (SDD §12.3, carried over from UniBooks). List predicates bind ONE array and expand it in SQL, so a statement's parameter
 * count does not grow with the list (D1 capped it at 100; Postgres allows 65535, but one parameter also keeps the query text,
 * and so the prepared statement, the same for any length).
 */
import { getTableName, sql, type AnyColumn, type SQL, type SQLWrapper } from 'drizzle-orm';

/** A JSON array of values as a row source with one text (or bigint) column `e`, from a single bound parameter. */
function elements(values: readonly (string | number)[]): SQL {
  const json = JSON.stringify(values);
  return values.every((v) => typeof v === 'number')
    ? sql`(SELECT e::bigint AS e FROM jsonb_array_elements_text(${json}::jsonb) AS e)`
    : sql`(SELECT e AS e FROM jsonb_array_elements_text(${json}::jsonb) AS e)`;
}

/**
 * The values as ONE bound Postgres array. Not a sub-select over a JSON array: Postgres cannot see how long that is, takes it for 100
 * rows, and then reads the whole table instead of the index (358 pages instead of 5 for the questions of one course).
 */
function arrayOf(values: readonly (string | number)[]): SQL {
  if (values.every((v) => typeof v === 'number')) return sql`${`{${values.join(',')}}`}::bigint[]`;
  return sql`${`{${values.map((v) => `"${String(v).replace(/[\\"]/g, '\\$&')}"`).join(',')}}`}::text[]`;
}

/** `col IN (…values)` with a single bound parameter. An empty list matches nothing. */
export function inList(column: SQLWrapper, values: readonly (string | number)[]): SQL {
  if (values.length === 0) return sql`FALSE`;
  return sql`${column} = ANY(${arrayOf(values)})`;
}

/**
 * `col IN (…)` for ids given as a list, or as a select of them when the statement must go out before they are known. The select becomes
 * an array first: Postgres then plans as for a list and uses the index, where it could take a sub-select for most of the table.
 */
export type Ids = readonly string[] | SQLWrapper;
export function inIds(column: SQLWrapper, ids: Ids): SQL {
  return Array.isArray(ids) ? inList(column, ids as readonly string[]) : sql`${column} = ANY(ARRAY(${(ids as SQLWrapper).getSQL()}))`;
}

/** A FROM item with one row per list value, in a column named `value`, from a single bound parameter (INSERT … SELECT). */
export function listTable(values: readonly (string | number)[]): SQL {
  return sql`(SELECT t.e AS value FROM ${elements(values)} AS t) AS list`;
}

/** `col NOT IN (…values)`; an empty list matches everything. */
export function notInList(column: SQLWrapper, values: readonly (string | number)[]): SQL {
  if (values.length === 0) return sql`TRUE`;
  return sql`${column} <> ALL(${arrayOf(values)})`;
}

/**
 * `"table"."column"`, for an outer column inside a correlated subquery used as a select field (carried over from UniBooks).
 * Drizzle leaves select fields of a single-table query unqualified, so `${t.id}` inside
 * `(SELECT … FROM other WHERE … = ${t.id})` renders `"id"` and SQLite binds it to the subquery's own table.
 */
export function outer(column: AnyColumn): SQL {
  return sql`${sql.identifier(getTableName(column.table))}.${sql.identifier(column.name)}`;
}

// ── JSON (Postgres jsonb) ─────────────────────────────────────────────────────────────────────────────────
// Every JSON construct the queries use goes through these helpers. The DO's own storage (durable-objects/live/store.ts) is
// SQLite and stays as it is.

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

type Column = 'bigint' | 'double precision' | 'text' | 'jsonb';

/**
 * The type a key's values have in the data: bigint for whole numbers (and true/false, read as 1/0, like SQLite's json_extract),
 * double precision for other numbers, text for strings, jsonb for arrays and objects. A key with no value at all is a bigint: it
 * is NULL everywhere, and a NULL bigint is accepted by a bigint, double or text column alike (the last by assignment cast).
 */
function typeOf(rows: readonly unknown[], key: string): Column {
  let seen: Column | undefined;
  for (const row of rows) {
    const v = (row as Record<string, unknown> | null)?.[key];
    if (v === null || v === undefined) continue;
    const t: Column =
      typeof v === 'string'
        ? 'text'
        : typeof v === 'boolean'
          ? 'bigint'
          : typeof v === 'number'
            ? Number.isInteger(v)
              ? 'bigint'
              : 'double precision'
            : 'jsonb';
    if (seen === undefined || seen === t) seen = t;
    else if (seen === 'bigint' && t === 'double precision') seen = t;
    else if (seen === 'double precision' && t === 'bigint') continue;
    else return 'text';
  }
  if (seen !== undefined) return seen;
  // No value to go by (every one null, or no rows): an id-, name- or text-looking key is text, anything else a bigint (the columns an
  // INSERT … SELECT fills are mostly numbers: order_seed, sort, …). A key that guesses wrong takes an explicit type ('key:text').
  return /(^|_)(id|ids|email|name|key|src|ref|no|label|title|text|code|kind|type|status|group)$|^[a-z]$/.test(key) ? 'text' : 'bigint';
}

/** true/false → 1/0 (what SQLite's json_extract gave), so a boolean never meets a bigint column. */
function flat(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(flat);
  if (value !== null && typeof value === 'object') return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, flat(v)]));
  return typeof value === 'boolean' ? (value ? 1 : 0) : value;
}

/**
 * A bound JSON array as a row source: `FROM ${jsonRows(json)}`, one row per element, from ONE bound parameter however long the
 * list. Read the rows through the same alias:
 *   - an array of objects: name the fields you read in `keys` (`jsonCol(alias, key)`); each is a column typed from the data
 *     (see typeOf), a key missing from an element is NULL. A key the data has but `keys` does not list is added too;
 *   - an array of scalars: leave `keys` out and read `jsonValue(alias)` (text, or bigint when every element is a number).
 * `jsonIndex(alias)` is the zero-based position in both.
 */
export function jsonRows(json: string, alias = 'j', keys?: readonly string[]): SQL {
  const a = sql.raw(checkAlias(alias));
  const parsed = JSON.parse(json) as unknown[];
  if (keys === undefined) {
    const numbers = parsed.length > 0 && parsed.every((v) => typeof v === 'number');
    const inner = numbers ? sql`e.value::bigint` : sql`e.value`;
    return sql`(SELECT ${inner} AS value, e.ord AS ord FROM jsonb_array_elements_text(${json}::jsonb) WITH ORDINALITY AS e(value, ord)) AS ${a}`;
  }
  const rows = parsed.map(flat);
  // A key may carry its type (`'student_no:text'`) where the data alone would guess wrong (a number-like text).
  const forced = new Map(keys.flatMap((k) => (k.includes(':') ? [[k.split(':')[0] as string, k.split(':')[1] as string] as const] : [])));
  const all = [
    ...new Set([
      ...keys.map((k) => k.split(':')[0] as string),
      ...rows.flatMap((r) => (r !== null && typeof r === 'object' ? Object.keys(r) : [])),
    ]),
  ];
  const def = sql.join(
    all.map((k) => sql`${sql.identifier(checkPath(k))} ${sql.raw(forced.get(k) ?? typeOf(rows, k))}`),
    sql`, `,
  );
  const names = sql.join(
    all.map((k) => sql.identifier(k)),
    sql`, `,
  );
  return sql`ROWS FROM (jsonb_to_recordset(${JSON.stringify(rows)}::jsonb) AS (${def})) WITH ORDINALITY AS ${a}(${names}, ord)`;
}

/**
 * A JSON array held in a column of the current row as a row source (`FROM t, ${jsonColumnRows(t.col)}`): one row per element,
 * read with jsonValue(alias) as text; `path` picks the array inside a JSON object column. Objects: name their fields in `keys`
 * and read them with jsonCol(alias, key) (typed by `types`, text by default).
 */
export function jsonColumnRows(column: SQLWrapper, alias = 'j', path?: string, keys?: Readonly<Record<string, Column>>): SQL {
  const a = sql.raw(checkAlias(alias));
  const at = path === undefined ? sql`(${column})::jsonb` : sql`((${column})::jsonb -> ${sql.raw(`'${checkPath(path)}'`)})`;
  if (keys === undefined) return sql`jsonb_array_elements_text(${at}) WITH ORDINALITY AS ${a}(value, ord)`;
  const def = sql.join(
    Object.entries(keys).map(([k, t]) => sql`${sql.identifier(checkPath(k))} ${sql.raw(t)}`),
    sql`, `,
  );
  return sql`jsonb_to_recordset(${at}) AS ${a}(${def})`;
}

/** Field of the current jsonRows element (`alias.key`). */
export function jsonCol(alias: string, path: string): SQL {
  return sql`${sql.identifier(checkAlias(alias))}.${sql.identifier(checkPath(path))}`;
}

/** The current jsonRows element itself (for an array of scalars). */
export function jsonValue(alias = 'j'): SQL {
  return sql.raw(`${checkAlias(alias)}.value`);
}

/** Zero-based position of the current jsonRows element. */
export function jsonIndex(alias = 'j'): SQL {
  return sql.raw(`(${checkAlias(alias)}.ord - 1)`);
}

/** Field of a JSON text column, as text (NULL when missing or JSON null). */
export function jsonField(column: SQLWrapper, path: string): SQL {
  return sql`((${column})::jsonb ->> ${sql.raw(`'${checkPath(path)}'`)})`;
}

/**
 * A JSON text column that holds text people typed, as text that can be cast to jsonb: JSON can spell a NUL (`\u0000`) and half a
 * surrogate pair, Postgres refuses the whole value for either, and one such text must not fail the statement. They become U+FFFD.
 * `JSON.stringify` escapes a surrogate only when it is half a pair; a backslash someone typed is stored as two, and what follows
 * it is no escape.
 */
export function typedJson(column: SQLWrapper): SQL {
  return sql`regexp_replace(${column}, '(?<!\\\\)((?:\\\\\\\\)*)\\\\u(?:0000|d[89a-f][0-9a-f]{2})', '\\1\\\\ufffd', 'gi')`;
}

/** `jsonField` for JSON that holds text people typed (see typedJson). */
export function jsonFieldOfTyped(column: SQLWrapper, path: string): SQL {
  return jsonField(typedJson(column), path);
}

/** Whether the JSON array at `column.path` holds the text `value`. */
export function jsonArrayHas(column: SQLWrapper, path: string, value: unknown): SQL {
  return sql`EXISTS (SELECT 1 FROM jsonb_array_elements_text(((${column})::jsonb -> ${sql.raw(`'${checkPath(path)}'`)})) AS o WHERE o = ${value})`;
}

/** Whether `column.path` holds a JSON string (not missing, null, a number…). */
export function jsonIsText(column: SQLWrapper, path: string): SQL {
  return sql`jsonb_typeof((${column})::jsonb -> ${sql.raw(`'${checkPath(path)}'`)}) = 'string'`;
}

/** Value under a computed key of a bound JSON object, as text. */
export function jsonLookup(json: string, key: SQLWrapper): SQL {
  return sql`(${json}::jsonb ->> ${key})`;
}
