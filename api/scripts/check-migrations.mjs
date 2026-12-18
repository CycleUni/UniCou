#!/usr/bin/env node
// npm run migrations:lint: expand/contract guard (docs/database.md). A migration that drops or renames a column or table breaks
// the previous Worker, which keeps serving while the migration is applied and after a rollback. Such a "contract" migration is
// allowed only when the file carries a marker comment that says it was meant (the old code is gone for a whole release):
//     -- contract: <why the previous release no longer reads this>
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { MIGRATIONS_DIR } from './migrations.mjs';

const MARKER = /^[ \t]*--[ \t]*contract:[ \t]*\S/im;
const BREAKING = [
  [/\bDROP\s+COLUMN\b/i, 'DROP COLUMN'],
  [/\bDROP\s+TABLE\b/i, 'DROP TABLE'],
  [/\bRENAME\s+(TO|COLUMN)\b/i, 'RENAME'],
  [/\bALTER\s+TABLE\s+\S+\s+RENAME\b/i, 'RENAME'],
];

/** What in one migration's text breaks the expand-only rule and has no `-- contract:` marker; [] = fine. */
export function contractViolations(sql) {
  if (MARKER.test(sql)) return [];
  // Comments are not statements: a note that mentions DROP COLUMN is fine.
  const code = sql.replace(/--[^\n]*/g, '').replace(/\/\*[\s\S]*?\*\//g, '');
  return [...new Set(BREAKING.filter(([re]) => re.test(code)).map(([, name]) => name))];
}

export function lintDir(dir = MIGRATIONS_DIR) {
  const problems = [];
  for (const name of readdirSync(dir)
    .filter((f) => /^\d{4}_.*\.sql$/.test(f))
    .sort()) {
    const found = contractViolations(readFileSync(join(dir, name), 'utf8'));
    if (found.length > 0) problems.push(`${name}: ${found.join(', ')}`);
  }
  return problems;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const problems = lintDir();
  if (problems.length > 0) {
    console.error(
      `Contract migration without a marker (docs/database.md, expand/contract):\n  ${problems.join('\n  ')}\nAdd "-- contract: <reason>" only once no running release reads what is removed.`,
    );
    process.exit(1);
  }
  console.log('migrations: expand-only (or marked as contract)');
}
