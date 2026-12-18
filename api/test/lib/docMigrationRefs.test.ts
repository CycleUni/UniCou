/**
 * Docs and code comments that name a migration must name one that exists in src/db/migrations: the D1 era's numbers
 * (0113, 0142, ...) were folded into 0001_init.sql, and a runbook step pointing at a missing file is worse than none.
 */
/// <reference types="vite/client" />
import { describe, expect, it } from 'vitest';

const migrationFiles = import.meta.glob('../../src/db/migrations/*.sql', { query: '?url', import: 'default' });
const docs = import.meta.glob<string>(['../../../docs/*.md', '../../../README.md', '../../README.md'], {
  query: '?raw',
  import: 'default',
  eager: true,
});
const sources = import.meta.glob<string>('../../src/**/*.ts', { query: '?raw', import: 'default', eager: true });

const MIGRATIONS = Object.keys(migrationFiles).map((p) => p.slice(p.lastIndexOf('/') + 1));
const NUMBERS = new Set(MIGRATIONS.map((f) => f.slice(0, 4)));
const files = { ...docs, ...sources };

describe('migration references in docs and comments', () => {
  it('names only migration files that exist', () => {
    const problems: string[] = [];
    for (const [f, text] of Object.entries(files)) {
      for (const m of text.matchAll(/\b(0\d{3}_[a-z0-9_]+\.sql)\b/g)) {
        if (!MIGRATIONS.includes(m[1] ?? '')) problems.push(`${f}: ${m[1]}`);
      }
      for (const m of text.matchAll(/migrations?[ `*]+(0\d{3})\b(?!_)/gi)) {
        if (!NUMBERS.has(m[1] ?? '')) problems.push(`${f}: migration ${m[1]}`);
      }
    }
    expect(problems).toEqual([]);
  });

  it('has the baseline the docs point to', () => {
    expect(MIGRATIONS).toContain('0001_init.sql');
    // The globs found something to check (a wrong path would make the first test pass vacuously).
    expect(Object.keys(docs).some((p) => p.endsWith('runbook-launch.md'))).toBe(true);
    expect(Object.keys(sources).length).toBeGreaterThan(50);
  });
});
