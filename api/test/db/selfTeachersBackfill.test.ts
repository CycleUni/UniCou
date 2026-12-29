/// <reference types="vite/client" />
/** The backfill of 0036_self_teachers.sql: which of today's teachers made themselves one (SDD §22.108). */
import { expect, it } from 'vitest';
import migration from '../../src/db/migrations/0036_self_teachers.sql?raw';
import { d1, withClient } from '../pg';
import { createUser } from '../helpers/fixtures';

it('takes teachers whose latest application was approved by their own claim, and nobody else', async () => {
  /** An account with these applications, oldest first; `at` = when it was decided. */
  const person = async (
    role: 'teacher' | 'student' | 'admin',
    apps: { status: string; via: string | null; at: number | null; updated?: number }[],
  ) => {
    const { id } = await createUser({ role });
    for (const [i, a] of apps.entries())
      await d1
        .prepare(
          `INSERT INTO teacher_applications (id, user_id, status, closed_via, reject_reason, reviewed_at, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
        )
        .bind(crypto.randomUUID(), id, a.status, a.via, a.status === 'rejected' ? 'no' : null, a.at, 100 + i, a.updated ?? a.at ?? 0)
        .run();
    return id;
  };
  const self = { status: 'approved', via: 'self', at: 500 };
  const admin = { status: 'approved', via: 'admin', at: 600 };
  const made = await person('teacher', [{ status: 'rejected', via: 'admin', at: 400 }, self]);
  const undated = await person('teacher', [{ ...self, at: null, updated: 700 }]);
  const others = [
    await person('teacher', []),
    await person('teacher', [admin]),
    await person('teacher', [self, admin]),
    await person('teacher', [self, { status: 'approved', via: 'sso', at: 600 }]),
    await person('teacher', [{ status: 'withdrawn', via: 'self', at: 500 }]),
    await person('student', [self]),
    await person('admin', [self]),
  ];
  const gone = await person('teacher', [self]);
  await d1.prepare('UPDATE users SET deleted_at = 1 WHERE id = ?').bind(gone).run();

  // The statement as the migration has it; the table itself is there already.
  await withClient((sql) => sql.unsafe(migration.slice(migration.indexOf('INSERT INTO self_teachers'))));

  const { results } = await d1
    .prepare('SELECT user_id, since, notified_at FROM self_teachers ORDER BY since')
    .all<{ user_id: string; since: number; notified_at: number | null }>();
  expect(results).toEqual([
    { user_id: made, since: 500, notified_at: null },
    { user_id: undated, since: 700, notified_at: null },
  ]);
  expect(results.some((r) => [...others, gone].includes(r.user_id))).toBe(false);
});
