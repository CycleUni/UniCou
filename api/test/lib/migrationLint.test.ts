/// <reference types="vite/client" />
/** The expand/contract guard (scripts/check-migrations.mjs). */
import { describe, expect, it } from 'vitest';
import { contractViolations } from '../../scripts/check-migrations.mjs';

describe('migration expand/contract lint', () => {
  it('lets additive statements through', () => {
    expect(contractViolations('ALTER TABLE users ADD COLUMN x BIGINT; CREATE TABLE t (id TEXT); CREATE INDEX i ON t (id);')).toEqual([]);
  });

  it('flags DROP COLUMN, DROP TABLE and RENAME', () => {
    expect(contractViolations('ALTER TABLE users DROP COLUMN x;')).toEqual(['DROP COLUMN']);
    expect(contractViolations('DROP TABLE old;')).toEqual(['DROP TABLE']);
    expect(contractViolations('ALTER TABLE a RENAME TO b;')).toEqual(['RENAME']);
    expect(contractViolations('ALTER TABLE a RENAME COLUMN x TO y;')).toEqual(['RENAME']);
  });

  it('accepts them with a `-- contract:` marker, and ignores mentions in comments', () => {
    expect(contractViolations('-- contract: 1.4 no longer reads x\nALTER TABLE users DROP COLUMN x;')).toEqual([]);
    expect(contractViolations('-- we will DROP COLUMN x later\nALTER TABLE users ADD COLUMN y BIGINT;')).toEqual([]);
    expect(contractViolations('-- contract:\nDROP TABLE t;')).toEqual(['DROP TABLE']);
  });

  it('every migration in the repository passes', () => {
    const files = import.meta.glob<string>('../../src/db/migrations/*.sql', { query: '?raw', import: 'default', eager: true });
    expect(Object.keys(files).length).toBeGreaterThan(0);
    const bad = Object.entries(files).filter(([, sql]) => contractViolations(sql).length > 0);
    expect(bad.map(([f]) => f)).toEqual([]);
  });
});
