import { env } from 'cloudflare:workers';
import { asc } from 'drizzle-orm';
import { drizzle } from 'drizzle-orm/d1';
import { describe, expect, it } from 'vitest';
import { users } from '../../src/db/schema';
import { inList, notInList } from '../../src/lib/sql';

const db = drizzle(env.UNICOU_DB);
const T = 1_790_000_000_000;

describe('inList / notInList (json_each, SDD §12.3)', () => {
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
  });
});
