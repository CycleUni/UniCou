import { d1 } from '../pg';
/**
 * Deletion lists are kept by hand (jobs/purgeCourses.ts, services/accounts/deletion.ts) and most foreign keys are NO ACTION, so a new
 * table that points at a course or a user can break (or silently skip) a delete. These read the live schema against those lists.
 */
import { describe, expect, it } from 'vitest';
import { PURGED_TABLES } from '../../src/jobs/purgeCourses';
import { ERASED_USER_TABLES, RETAINED_USER_TABLES } from '../../src/services/accounts/deletion';

interface Fk {
  child: string;
  parent: string;
  action: string;
}

async function foreignKeys(): Promise<Fk[]> {
  return (
    await d1
      .prepare(
        `SELECT c.conrelid::regclass::text AS child, c.confrelid::regclass::text AS parent, c.confdeltype::text AS action
           FROM pg_constraint c WHERE c.contype = 'f' AND c.connamespace = 'public'::regnamespace`,
      )
      .all<Fk>()
  ).results;
}

describe('course purge: foreign keys', () => {
  // Rows kept on purpose when the course goes (see the header of jobs/purgeCourses.ts).
  const kept = ['audit_events'];

  it('every table with a foreign key to a purged table is purged too, or goes with ON DELETE CASCADE / SET NULL', async () => {
    const gaps = (await foreignKeys())
      .filter((f) => f.child !== f.parent && PURGED_TABLES.includes(f.parent) && f.action === 'a')
      .filter((f) => !PURGED_TABLES.includes(f.child) && !kept.includes(f.child))
      .map((f) => `${f.child} -> ${f.parent}`);
    expect(gaps).toEqual([]);
  });

  it('children are deleted before the parents they point at', async () => {
    const order = new Map(PURGED_TABLES.map((t, i) => [t, i] as const));
    const both = (await foreignKeys())
      .filter((f) => f.child !== f.parent && f.action === 'a')
      .filter((f) => order.has(f.child) && order.has(f.parent));
    expect(both.length).toBeGreaterThan(20); // the check is not vacuous
    const wrong = both
      .filter((f) => {
        const c = order.get(f.child);
        const p = order.get(f.parent);
        return c !== undefined && p !== undefined && c > p;
      })
      .map((f) => `${f.child} must come before ${f.parent}`);
    expect(wrong).toEqual([]);
  });
});

describe('account deletion: foreign keys to users', () => {
  it('every table pointing at a user is either erased or retained on purpose', async () => {
    const tables = [...new Set((await foreignKeys()).filter((f) => f.parent === 'users' && f.child !== 'users').map((f) => f.child))];
    const known = new Set([...ERASED_USER_TABLES, ...RETAINED_USER_TABLES]);
    expect(tables.filter((t) => !known.has(t))).toEqual([]);
    // And the lists name no table that is gone.
    expect([...known].filter((t) => !tables.includes(t))).toEqual([]);
  });
});
