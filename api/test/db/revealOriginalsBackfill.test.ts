/// <reference types="vite/client" />
/** The backfill of 0032_reveal_original_files.sql: which responses recorded before it get the full list of their originals (SDD §22.61). */
import { expect, it } from 'vitest';
import migration from '../../src/db/migrations/0032_reveal_original_files.sql?raw';
import { d1, withClient } from '../pg';
import { createCourse, createUser } from '../helpers/fixtures';

it('fills in the list where the submission is still the one the response was about, and nowhere else', async () => {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher);
  const hid = crypto.randomUUID();
  await d1
    .prepare(
      `INSERT INTO assignments (id, course_id, title, status, due_at, created_by, created_at, updated_at) VALUES (?, ?, 'HW', 'published', 1, ?, 1, 1)`,
    )
    .bind(hid, cid, teacher.id)
    .run();

  /** A student who handed in `n` files (`list`: as stored) and whose response, recorded before 0032, names `original`. */
  const student = async (list: (ids: string[]) => string, original: (ids: string[]) => string | null) => {
    const { id: uid } = await createUser({ role: 'student' });
    const ids = [crypto.randomUUID(), crypto.randomUUID(), crypto.randomUUID()];
    for (const id of ids)
      await d1
        .prepare(
          `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at) VALUES (?, ?, ?, 'assignment_submission', ?, 'application/zip', 1, 'committed', 1, 1)`,
        )
        .bind(id, uid, cid, id)
        .run();
    await d1
      .prepare(`INSERT INTO assignment_submissions (assignment_id, user_id, file_id, file_ids_json, submitted_at) VALUES (?, ?, ?, ?, 1)`)
      .bind(hid, uid, ids[0], list(ids))
      .run();
    await d1
      .prepare(`INSERT INTO assignment_reveal_replies (assignment_id, user_id, opened_at, original_file_id) VALUES (?, ?, 1, ?)`)
      .bind(hid, uid, original(ids))
      .run();
    return { uid, ids };
  };
  const all = JSON.stringify;
  const first = (ids: string[]) => ids[0] ?? null;
  const unchanged = await student(all, first);
  const replaced = await student(all, () => crypto.randomUUID());
  const onlyOpened = await student(all, () => null);
  const singleFileForm = await student(() => '[]', first);

  // The statement as the migration has it; the column itself is there already.
  await withClient((sql) => sql.unsafe(migration.slice(migration.indexOf('UPDATE assignment_reveal_replies'))));

  const listOf = async (uid: string) =>
    (
      await d1
        .prepare(`SELECT original_file_ids_json AS list FROM assignment_reveal_replies WHERE assignment_id = ? AND user_id = ?`)
        .bind(hid, uid)
        .first<{ list: string | null }>()
    )?.list;
  expect(await listOf(unchanged.uid)).toBe(JSON.stringify(unchanged.ids));
  for (const s of [replaced, onlyOpened, singleFileForm]) expect(await listOf(s.uid)).toBeNull();
});
