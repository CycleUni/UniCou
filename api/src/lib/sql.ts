/**
 * SQL fragments (SDD §12.3, 承襲 UniBooks). D1 caps a statement at 100 bound parameters, so list
 * predicates bind ONE JSON array and expand it with json_each.
 */
import { sql, type SQL, type SQLWrapper } from 'drizzle-orm';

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
