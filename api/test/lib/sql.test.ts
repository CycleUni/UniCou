import { env } from 'cloudflare:workers';
import { asc, sql } from 'drizzle-orm';
import { drizzle } from 'drizzle-orm/postgres-js';
import postgres from 'postgres';
import { asFlag, asNumber } from '../../src/db';
import { describe, expect, it } from 'vitest';
import { users } from '../../src/db/schema';
import { inList, jsonArrayHas, jsonCol, jsonField, jsonIndex, jsonLookup, jsonRows, jsonValue, notInList } from '../../src/lib/sql';

// The binding, not TEST_DATABASE_URL: process.env does not reach the Workers runtime, so that would be the default database.
const db = drizzle(postgres(env.UNICOU_DB.connectionString, { max: 1, fetch_types: false, types: { bigint: asNumber, boolean: asFlag } }));
const T = 1_790_000_000_000;

describe('inList / notInList (one bound array, SDD §12.3)', () => {
  it('handles more than D1’s 100-parameter limit with a single binding', async () => {
    const rows = Array.from({ length: 250 }, (_, i) => ({
      id: `sql-${String(i).padStart(3, '0')}`,
      email: `sql${i}@e.edu`,
      displayName: 'S',
      createdAt: T,
      updatedAt: T,
    }));
    for (let i = 0; i < rows.length; i += 5) await db.insert(users).values(rows.slice(i, i + 5)); // 9 params per row, D1 caps at 100
    const wanted = rows.filter((_, i) => i % 2 === 0).map((r) => r.id);
    const got = await db.select({ id: users.id }).from(users).where(inList(users.id, wanted)).orderBy(asc(users.id));
    expect(got.map((r) => r.id)).toEqual(wanted);

    const query = db.select({ id: users.id }).from(users).where(inList(users.id, wanted)).toSQL();
    expect(query.params).toHaveLength(1);
  });

  it('empty lists match nothing / everything', async () => {
    await db.insert(users).values({ id: 'sql-empty', email: 'sqlempty@e.edu', displayName: 'S', createdAt: T, updatedAt: T });
    expect(await db.select().from(users).where(inList(users.id, []))).toEqual([]);
    expect((await db.select().from(users).where(notInList(users.id, []))).length).toBeGreaterThan(0);
  });

  it('is injection-safe: values are data, not SQL', async () => {
    const got = await db
      .select()
      .from(users)
      .where(inList(users.id, ["x') OR 1=1 --"]));
    expect(got).toEqual([]);
    // Everything an array literal gives a meaning to arrives as the text it is.
    const odd = ['a,b', '{x}', 'say "hi"', 'back\\slash', 'NULL', '', ' space ', "it's"];
    const rows = await db.execute<{ v: string }>(
      sql`SELECT v.v FROM (VALUES ${sql.join(
        [...odd, 'other', 'a'].map((x) => sql`(${x}::text)`),
        sql`, `,
      )}) AS v(v) WHERE ${inList(sql`v.v`, odd)}`,
    );
    expect(rows.map((r) => r.v)).toEqual(odd);
    const left = await db.execute<{ v: number }>(
      sql`SELECT v.v FROM (VALUES (1::bigint), (2), (3)) AS v(v) WHERE ${notInList(sql`v.v`, [1, 3])}`,
    );
    expect(left.map((r) => r.v)).toEqual([2]);
  });
});

describe('JSON helpers (docs/database.md: the only place that knows the JSON functions)', () => {
  it('reads a bound JSON array as rows with one parameter', async () => {
    const json = JSON.stringify([
      { id: 'a', n: 1 },
      { id: 'b', n: 2 },
    ]);
    const q = sql`SELECT ${jsonCol('j', 'id')} AS id, ${jsonCol('j', 'n')} AS n, ${jsonIndex()} AS i FROM ${jsonRows(json, 'j', ['id', 'n'])}`;
    const rows = await db.execute<{ id: string; n: number; i: number }>(q);
    expect(rows).toEqual([
      { id: 'a', n: 1, i: 0 },
      { id: 'b', n: 2, i: 1 },
    ]);
  });

  it('scalar arrays, JSON columns, membership and computed keys', async () => {
    const scalars = await db.execute<{ v: string }>(sql`SELECT ${jsonValue('x')} AS v FROM ${jsonRows('["p","q"]', 'x')}`);
    expect(scalars.map((r) => r.v)).toEqual(['p', 'q']);
    const doc = sql`${'{"options":["o1","o2"],"k":"v"}'}`;
    const [row] = await db.execute<{ k: string; has1: number; has3: number; look: string }>(
      sql`SELECT ${jsonField(doc, 'k')} AS k, ${jsonArrayHas(doc, 'options', 'o1')} AS has1, ${jsonArrayHas(doc, 'options', 'o3')} AS has3,
                 ${jsonLookup('{"x-1":"found"}', sql`'x-1'`)} AS look`,
    );
    expect(row).toEqual({ k: 'v', has1: 1, has3: 0, look: 'found' });
  });

  it('rejects paths and aliases that could inject SQL', () => {
    expect(() => jsonCol('j', "id') OR 1=1 --")).toThrow(/invalid JSON path/);
    expect(() => jsonRows('[]', 'j; DROP TABLE users')).toThrow(/invalid alias/);
  });
});
