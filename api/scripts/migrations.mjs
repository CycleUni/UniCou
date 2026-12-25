// Applies src/db/migrations/*.sql in order to a Postgres database, each file once and in its own transaction (recorded in
// schema_migrations with the SHA-256 of the file). Used by `npm run migrate` (Neon, direct connection) and by the tests' global
// setup (local Postgres).
//  - Two runs at once (two deploys, a retry) take turns: every step holds pg_advisory_xact_lock(LOCK), and a file is re-checked as
//    "applied or not" inside the lock, so none runs twice.
//  - An applied file that no longer matches its recorded checksum fails the run: history is not edited, a change is a new file.
//    Rows from before checksums existed are filled in with the file as it is now, the first time they are seen.
import { createHash } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const MIGRATIONS_DIR = fileURLToPath(new URL('../src/db/migrations/', import.meta.url));

/** Any constant; the same one for every runner. */
const LOCK = 7_340_201_001;

const checksum = (body) => createHash('sha256').update(body).digest('hex');

/** @param {import('postgres').Sql} sql */
export async function applyMigrations(sql, dir = MIGRATIONS_DIR, log = () => {}) {
  const files = readdirSync(dir)
    .filter((f) => /^\d{4}_.*\.sql$/.test(f))
    .sort()
    .map((name) => {
      const body = readFileSync(join(dir, name), 'utf8');
      return { name, body, sum: checksum(body) };
    });

  const changed = await sql.begin(async (tx) => {
    await tx`SELECT pg_advisory_xact_lock(${LOCK})`;
    await tx`CREATE TABLE IF NOT EXISTS schema_migrations (name TEXT PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())`;
    await tx`ALTER TABLE schema_migrations ADD COLUMN IF NOT EXISTS checksum TEXT`;
    const bad = [];
    for (const row of await tx`SELECT name, checksum FROM schema_migrations`) {
      const file = files.find((f) => f.name === row.name);
      if (!file) continue; // applied by a newer release than this checkout; not ours to judge
      if (row.checksum === null) await tx`UPDATE schema_migrations SET checksum = ${file.sum} WHERE name = ${row.name}`;
      else if (row.checksum !== file.sum) bad.push(row.name);
    }
    return bad;
  });
  if (changed.length > 0)
    throw new Error(
      `migration file(s) changed after they were applied: ${changed.join(', ')}. Restore them and put the change in a new migration.`,
    );

  for (const file of files) {
    const applied = await sql.begin(async (tx) => {
      await tx`SELECT pg_advisory_xact_lock(${LOCK})`;
      const [row] = await tx`SELECT 1 AS one FROM schema_migrations WHERE name = ${file.name}`;
      if (row) return false;
      await tx.unsafe(file.body);
      await tx`INSERT INTO schema_migrations (name, checksum) VALUES (${file.name}, ${file.sum})`;
      return true;
    });
    if (applied) log(`applied ${file.name}`);
  }
}
