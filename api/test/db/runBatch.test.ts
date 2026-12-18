import { env } from 'cloudflare:workers';
import { asc, count, desc, eq, sql } from 'drizzle-orm';
import { afterEach, beforeAll, describe, expect, it } from 'vitest';
import { courseMembers, courses, createDb, runBatch, setQueryProbe, users, withDb, writtenRows, type Database } from '../../src/db';
import { d1 } from '../pg';

const T = 1_790_000_000_000;

beforeAll(async () => {
  for (const id of ['rb-a', 'rb-b', 'rb-c']) {
    await d1
      .prepare(`INSERT INTO users (id, email, display_name, created_at, updated_at) VALUES (?, ?, ?, ?, ?)`)
      .bind(id, `${id}@example.edu`, `User ${id}`, T, T)
      .run();
  }
  await d1
    .prepare(`INSERT INTO courses (id, owner_id, title, created_at, updated_at) VALUES ('rb-c1', 'rb-a', 'It''s $1 a course', ?, ?)`)
    .bind(T, T)
    .run();
  for (const [i, id] of ['rb-b', 'rb-c'].entries()) {
    await d1
      .prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, seat_no, joined_via, created_at) VALUES ('rb-c1', ?, 'student', ?, 'manual', ?)`,
      )
      .bind(id, i + 1, T + i)
      .run();
  }
});

/** A count, a boolean expression (read as 1 / 0) and a quoted literal that looks like a placeholder. */
const counted = { n: count(), named: sql<number>`bool_or(${users.displayName} LIKE ${'User %'})`, literal: sql<string>`'$1 kept'` };

function reads(db: Database) {
  return [
    db.select().from(courses).where(eq(courses.id, 'rb-c1')),
    db
      .select({ id: users.id, name: users.displayName, seat: courseMembers.seatNo, course: courses.title })
      .from(courseMembers)
      .innerJoin(users, eq(users.id, courseMembers.userId))
      .innerJoin(courses, eq(courses.id, courseMembers.courseId))
      .where(eq(courseMembers.courseId, 'rb-c1'))
      .orderBy(desc(courseMembers.seatNo)),
    db.select(counted).from(users).where(eq(users.id, 'rb-b')),
    db.select({ id: users.id }).from(users).where(eq(users.id, 'nobody')),
    db.select().from(courseMembers).innerJoin(users, eq(users.id, courseMembers.userId)).orderBy(asc(courseMembers.seatNo)).limit(1),
  ] as const;
}

/** `fn` with a request's own client (`withDb`, as every request has), whose every statement sent (BEGIN and COMMIT too) is in `sent`. */
function watched(fn: (client: { db: Database; sent: string[] }) => Promise<void>): Promise<void> {
  return withDb(undefined, async () => {
    const sent: string[] = [];
    setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
    const db = createDb(env.UNICOU_DB);
    setQueryProbe(undefined);
    await fn({ db, sent });
  });
}

afterEach(() => {
  setQueryProbe(undefined);
});

describe('runBatch', () => {
  it('selects alone are read with ONE statement, and each result is what awaiting it alone gives', () =>
    watched(async ({ db, sent }) => {
      const alone: unknown[] = [];
      for (const q of reads(db)) alone.push(await q);
      sent.length = 0;
      const batched = await runBatch(db, reads(db));
      expect(sent).toHaveLength(1);
      expect(batched).toEqual(alone);
      expect(batched[0][0]?.title).toBe("It's $1 a course");
      expect(batched[0][0]?.joinCodeEnabled).toBe(true);
      expect(batched[1].map((r) => r.seat)).toEqual([2, 1]);
      expect(batched[2]).toEqual([{ n: 1, named: 1, literal: '$1 kept' }]);
      expect(batched[3]).toEqual([]);
      expect(batched[4][0]?.users.id).toBe('rb-b');
    }));

  it('one statement is sent alone, with no transaction around it', () =>
    watched(async ({ db, sent }) => {
      const [done] = await runBatch(db, [db.update(users).set({ displayName: 'Renamed' }).where(eq(users.id, 'rb-c'))]);
      expect(sent).toHaveLength(1);
      expect(writtenRows(done)).toBe(1);
    }));

  it('writes stay one transaction: all or nothing', () =>
    watched(async ({ db, sent }) => {
      const both = runBatch(db, [
        db.update(users).set({ displayName: 'First' }).where(eq(users.id, 'rb-b')),
        db.update(users).set({ displayName: '' }).where(eq(users.id, 'rb-a')),
      ]);
      await expect(both).rejects.toThrow();
      expect(sent.filter((q) => q === 'BEGIN' || q === 'COMMIT')).toEqual(['BEGIN', 'COMMIT']);
      const [row] = await db.select({ name: users.displayName }).from(users).where(eq(users.id, 'rb-b'));
      expect(row?.name).toBe('User rb-b');
    }));
});

describe('queries awaited together', () => {
  it('go out one at a time, each with its own result (pipelined outside a transaction, they hang through Hyperdrive)', () =>
    watched(async ({ db, sent }) => {
      const [a, b, [c, d]] = await Promise.all([
        db.select({ id: users.id }).from(users).where(eq(users.id, 'rb-a')),
        db.select({ id: courses.id }).from(courses).where(eq(courses.id, 'rb-c1')),
        runBatch(db, [db.select({ n: count() }).from(courseMembers), db.select({ id: users.id }).from(users).where(eq(users.id, 'rb-b'))]),
      ]);
      expect([a, b, d]).toEqual([[{ id: 'rb-a' }], [{ id: 'rb-c1' }], [{ id: 'rb-b' }]]);
      expect(c[0]?.n).toBeGreaterThanOrEqual(2);
      expect(sent).toHaveLength(3);
    }));
});
