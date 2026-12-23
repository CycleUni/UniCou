/** A failed query must not carry its bound values into logs, Sentry or the runtime's own report (SDD §22.76). */
import { eq, sql } from 'drizzle-orm';
import { describe, expect, it } from 'vitest';
import { createDb, users } from '../../src/db';
import { testEnv } from '../helpers/app';

const SECRET = 'sentinel.student@school.edu';

async function failure(run: () => PromiseLike<unknown>): Promise<Error & { params?: unknown }> {
  try {
    await run();
  } catch (e) {
    return e as Error;
  }
  throw new Error('the query was expected to fail');
}

describe('a failed query', () => {
  const db = () => createDb(testEnv().UNICOU_DB);

  it('keeps the SQL and the Postgres error, never the bound values', async () => {
    const e = await failure(() =>
      db()
        .select({ n: sql`no_such_column` })
        .from(users)
        .where(eq(users.email, SECRET)),
    );
    expect(e.message).toContain('Failed query: select no_such_column');
    expect((e.cause as { code?: string }).code).toBe('42703');
    for (const text of [e.message, e.stack ?? '', JSON.stringify(e), String(e.params)]) expect(text).not.toContain(SECRET);
  });

  it('covers writes and raw statements too', async () => {
    const write = await failure(() =>
      db()
        .update(users)
        .set({ displayName: SECRET })
        .where(eq(users.id, 'x'))
        .returning({ n: sql`no_such_column` }),
    );
    const raw = await failure(() => db().execute(sql`SELECT no_such_column WHERE ${SECRET} = ''`));
    for (const e of [write, raw]) {
      expect(e.message).toContain('Failed query');
      expect(`${e.message}${e.stack ?? ''}`).not.toContain(SECRET);
    }
  });
});
