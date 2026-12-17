/**
 * Column helpers that keep the D1-era schema files readable on Postgres. Every SQLite INTEGER is a BIGINT here (epoch milliseconds,
 * counters, 0/1 flags: src/db/migrations/0001_init.sql); postgres.js reads BIGINT and NUMERIC back as JS numbers (src/db/index.ts
 * `asNumber`; every value is far below 2^53). `integer(name, { mode: 'boolean' })` is a 0/1 BIGINT read and written as a boolean,
 * exactly as the SQLite driver did, so the rows keep their shape and raw SQL keeps comparing flags with 0 and 1.
 */
import { bigint, customType, doublePrecision } from 'drizzle-orm/pg-core';

const flag = customType<{ data: boolean; driverData: number }>({
  dataType: () => 'bigint',
  toDriver: (value) => (value ? 1 : 0),
  fromDriver: (value) => (value as unknown as number | string) != 0,
});

export function integer(name: string, config: { mode: 'boolean' }): ReturnType<typeof flag>;
export function integer(name: string): ReturnType<typeof bigint<string, 'number'>>;
export function integer(name: string, config?: { mode: 'boolean' }) {
  return config?.mode === 'boolean' ? flag(name) : bigint(name, { mode: 'number' });
}

/** SQLite REAL → DOUBLE PRECISION. */
export const real = doublePrecision;
