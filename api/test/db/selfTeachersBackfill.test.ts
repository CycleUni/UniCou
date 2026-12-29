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
  // Confirmed since, which left no trace in the applications.
  const bySchool = await person('teacher', [self]);
  const student = await person('teacher', [{ ...self, at: 800 }]);
  const refused = await person('teacher', [{ ...self, at: 900 }]);
  for (const [id, affiliation, blocked] of [
    [bySchool, 'faculty@x.edu;member', null],
    [student, 'member; Student@x.edu', null],
    [refused, 'faculty', 1],
  ] as const)
    await d1
      .prepare('INSERT INTO user_school_identities (user_id, affiliation, auto_teacher_blocked_at) VALUES (?, ?, ?)')
      .bind(id, affiliation, blocked)
      .run();
  const byAdmin = await person('teacher', [self]);
  const adminBefore = await person('teacher', [{ ...self, at: 1000 }]);
  for (const id of [byAdmin, adminBefore])
    await d1
      .prepare(
        `INSERT INTO audit_events (id, action, target_type, target_id, details_json, created_at) VALUES (?, 'admin.user_update', 'user', ?, ?, 950)`,
      )
      .bind(crypto.randomUUID(), id, JSON.stringify({ role: 'teacher' }))
      .run();
  const byMail = await person('teacher', [self]);
  const studentMail = await person('teacher', [{ ...self, at: 1100 }]);
  await d1.prepare('UPDATE users SET email = ? WHERE id = ?').bind('prof@staff.example.edu', byMail).run();
  await d1.prepare('UPDATE users SET email = ? WHERE id = ?').bind('kid@stu.example.edu', studentMail).run();
  await d1
    .prepare(
      `INSERT INTO schools (id, name, uniauth_domains_json, uniauth_student_domain, auto_approve_staff_domain, created_at, updated_at)
       VALUES ('backfill-school', 'Backfill', '["staff.example.edu","stu.example.edu"]', 'stu.example.edu', 1, 0, 0)`,
    )
    .run();
  others.push(bySchool, byAdmin, byMail);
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
    { user_id: student, since: 800, notified_at: null },
    { user_id: refused, since: 900, notified_at: null },
    { user_id: adminBefore, since: 1000, notified_at: null },
    { user_id: studentMail, since: 1100, notified_at: null },
  ]);
  expect(results.some((r) => [...others, gone].includes(r.user_id))).toBe(false);
});
