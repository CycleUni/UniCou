import { d1 } from '../pg';
import { getTableConfig } from 'drizzle-orm/pg-core';
import { describe, expect, it } from 'vitest';
import { questionSets } from '../../src/db/questionSets';
import { assignmentRevealReplies } from '../../src/db/reveal';
import { allTables } from '../../src/db/schema';

const db = d1;
const T = 1_790_000_000_000;

async function columns(table: string): Promise<string[]> {
  const { results } = await db
    .prepare(
      `SELECT column_name AS name FROM information_schema.columns WHERE table_schema = 'public' AND table_name = ? ORDER BY ordinal_position`,
    )
    .bind(table)
    .all<{ name: string }>();
  return results.map((r) => r.name);
}

async function indexes(table: string): Promise<Map<string, { unique: boolean; partial: boolean }>> {
  const { results } = await db
    .prepare(
      `SELECT c.relname AS name, CASE WHEN i.indisunique THEN 1 ELSE 0 END AS u, CASE WHEN i.indpred IS NOT NULL THEN 1 ELSE 0 END AS p FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid JOIN pg_class t ON t.oid = i.indrelid JOIN pg_namespace n ON n.oid = t.relnamespace WHERE n.nspname = 'public' AND t.relname = ?`,
    )
    .bind(table)
    .all<{ name: string; u: number; p: number }>();
  return new Map(results.filter((r) => !r.name.endsWith('_pkey')).map((r) => [r.name, { unique: r.u === 1, partial: r.p === 1 }]));
}

const run = (sql: string, ...args: unknown[]) =>
  db
    .prepare(sql)
    .bind(...args)
    .run();

async function user(id: string, email = `${id}@example.edu`) {
  await run(`INSERT INTO users (id, email, display_name, created_at, updated_at) VALUES (?, ?, 'U', ?, ?)`, id, email, T, T);
}
async function course(id: string, owner: string, joinCode: string | null = null) {
  await run(
    `INSERT INTO courses (id, owner_id, title, join_code, created_at, updated_at) VALUES (?, ?, 'C', ?, ?, ?)`,
    id,
    owner,
    joinCode,
    T,
    T,
  );
}
async function member(
  courseId: string,
  userId: string,
  role: string,
  extra: { seat?: number | null; studentNo?: string | null; status?: string } = {},
) {
  await run(
    `INSERT INTO course_members (course_id, user_id, course_role, seat_no, student_no, joined_via, status, created_at, removed_at) VALUES (?, ?, ?, ?, ?, 'manual', ?, ?, ?)`,
    courseId,
    userId,
    role,
    extra.seat ?? null,
    extra.studentNo ?? null,
    extra.status ?? 'active',
    T,
    extra.status === 'removed' ? T : null,
  );
}

describe('the migrations match the drizzle schema', () => {
  it.each([...Object.values(allTables), questionSets, assignmentRevealReplies].map((t) => [getTableConfig(t).name, t] as const))(
    '%s columns',
    async (name, table) => {
      const expected = getTableConfig(table).columns.map((c) => c.name);
      expect(new Set(await columns(name))).toEqual(new Set(expected));
    },
  );
});

describe('indexes from SDD §8.3 exist', () => {
  const expected: Record<string, [string, boolean, boolean][]> = {
    users: [
      ['ux_users_email', true, true],
      ['ix_users_role', false, false],
    ],
    refresh_tokens: [
      ['ix_rt_family', false, false],
      ['ix_rt_user', false, false],
      ['ix_rt_expiry', false, false],
    ],
    one_time_tokens: [['ix_ott_user_purpose', false, false]],
    courses: [
      ['ux_courses_join_code', true, true],
      ['ix_courses_owner', false, false],
    ],
    course_members: [
      ['ix_cm_user', false, false],
      ['ix_cm_course_seat', false, false],
      ['ux_cm_course_seat', true, true],
      ['ux_cm_course_student_no', true, true],
      ['ix_cm_removed_no', false, true],
    ],
    folders: [
      ['ix_folders_course', false, false],
      ['ux_folders_auto_date', true, true],
    ],
    files: [
      ['ix_files_course', false, false],
      ['ix_files_set_media_committed', false, true],
    ],
    audit_events: [
      ['ix_audit_course', false, false],
      ['ix_audit_actor', false, false],
    ],
  };
  it.each(Object.entries(expected))('%s', async (table, list) => {
    const have = await indexes(table);
    for (const [name, unique, partial] of list) expect(have.get(name), name).toEqual({ unique, partial });
  });
});

describe('constraints', () => {
  it('every CHECK of files has been validated (0025)', async () => {
    const { results } = await db
      .prepare(`SELECT conname FROM pg_constraint WHERE conrelid = 'files'::regclass AND contype = 'c' AND NOT convalidated`)
      .all();
    expect(results).toEqual([]);
  });

  it('normalised, partial-unique email', async () => {
    await user('u-a', 'a@example.edu');
    await expect(user('u-b', 'A@example.edu')).rejects.toThrow(/check constraint/i);
    await expect(user('u-c', 'a@example.edu')).rejects.toThrow(/unique/i);
    await run(`UPDATE users SET deleted_at = ? WHERE id = 'u-a'`, T);
    await user('u-d', 'a@example.edu'); // allowed once the old row is soft-deleted
  });

  it('enum and boolean CHECKs', async () => {
    await expect(
      run(`INSERT INTO users (id, email, display_name, role, created_at, updated_at) VALUES ('x', 'x@e.edu', 'X', 'root', ?, ?)`, T, T),
    ).rejects.toThrow(/check constraint/i);
    await expect(
      run(`INSERT INTO users (id, email, display_name, is_banned, created_at, updated_at) VALUES ('y', 'y@e.edu', 'Y', 2, ?, ?)`, T, T),
    ).rejects.toThrow(/check constraint/i);
  });

  it('join codes: D-10 alphabet and partial uniqueness', async () => {
    await user('owner1');
    await course('c1', 'owner1', 'ABC234');
    await expect(course('c2', 'owner1', 'ABC234')).rejects.toThrow(/unique/i);
    await expect(course('c3', 'owner1', 'ABCO23')).rejects.toThrow(/check constraint/i); // contains O
    await expect(course('c4', 'owner1', 'abc234')).rejects.toThrow(/check constraint/i);
    await course('c5', 'owner1', null);
    await course('c6', 'owner1', null); // many disabled codes
    await run(`UPDATE courses SET deleted_at = ? WHERE id = 'c1'`, T);
    await course('c7', 'owner1', 'ABC234');
  });

  it('several teachers per course (SDD §22.14); seats and student numbers unique among active members', async () => {
    await user('o');
    await user('o2');
    await user('s1');
    await user('s2');
    await user('s3');
    await course('cm', 'o');
    await member('cm', 'o', 'owner');
    await member('cm', 'o2', 'owner'); // a co-teacher
    await member('cm', 's1', 'student', { seat: 1, studentNo: 'B11' });
    await expect(member('cm', 's2', 'student', { seat: 1 })).rejects.toThrow(/unique/i);
    await expect(member('cm', 's2', 'student', { studentNo: 'B11' })).rejects.toThrow(/unique/i);
    await member('cm', 's3', 'student', { seat: 1, studentNo: 'B11', status: 'removed' }); // removed rows keep history
    await expect(member('cm', 's2', 'ta', { seat: 2 })).rejects.toThrow(/check constraint/i); // staff have no seat
  });

  it('foreign keys are enforced', async () => {
    await expect(course('orphan', 'nobody')).rejects.toThrow(/foreign key/i);
  });

  it('one auto-dated folder per course and date', async () => {
    await user('of');
    await course('cf', 'of');
    await run(`INSERT INTO folders (id, course_id, name, auto_date, created_at) VALUES ('f1', 'cf', 'x', '2026-11-20', ?)`, T);
    await expect(
      run(`INSERT INTO folders (id, course_id, name, auto_date, created_at) VALUES ('f2', 'cf', 'y', '2026-11-20', ?)`, T),
    ).rejects.toThrow(/unique/i);
    await expect(
      run(`INSERT INTO folders (id, course_id, name, auto_date, created_at) VALUES ('f3', 'cf', 'z', '20261120', ?)`, T),
    ).rejects.toThrow(/check constraint/i);
  });

  it('finds the review progress of a question by index: deleting a question looks there (ON DELETE CASCADE)', async () => {
    expect((await indexes('review_states')).has('ix_review_states_item')).toBe(true);
  });
});
