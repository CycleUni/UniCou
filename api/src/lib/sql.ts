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
