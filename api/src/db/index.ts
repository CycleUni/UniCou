/**
 * Drizzle client over D1 (SDD §8.3, 承襲 UniBooks server/src/db/index.ts). Build one per use with
 * `createDb(env.UNICOU_DB)`; it is a thin wrapper, so there is nothing to cache or pass through context.
 * Inside the CourseLive DO, wrap the binding with dbOf() first so test fault injection still applies.
 */
import { drizzle } from 'drizzle-orm/d1';
import * as schema from './schema';

export function createDb(d1: D1Database) {
  return drizzle(d1, { schema });
}

export type Database = ReturnType<typeof createDb>;

export * from './schema';
export { schema };
