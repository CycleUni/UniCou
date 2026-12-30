/** AUTH_BACKEND=uniauth for the admin console: a UniAuth that knows who administers which school, and schools it knows. */
import type { Env } from '../../src/env';
import { bumpVersion } from '../../src/lib/cache';
import type { UniAuthRpc, UniAuthStaffScopes } from '../../src/lib/uniauth';
import { SCHOOL_LINKS_NS, type SchoolPermission } from '../../src/services/admin/staff';
import { d1 } from '../pg';
import { testEnv } from './app';
import { createSchool } from './fixtures';

const p = (...names: string[]) => names.map((n) => `unicou.school.${n}` as SchoolPermission);

/** UniAuth's roles for a school and their UniCou permissions (its services/staff.ts). */
export const JOBS = {
  school_owner: p('view', 'sources', 'import', 'teaching', 'audit'),
  school_it: p('view', 'sources', 'import', 'audit'),
  school_academic: p('view', 'import', 'teaching'),
} as const;
export type Job = keyof typeof JOBS;

export const uniauthIdOf = (schoolId: string) => `TW-${schoolId}`;

/** A school here that is linked to the shared registry. */
export async function linkedSchool(name?: string, id?: string): Promise<string> {
  const school = id ?? (await createSchool(name));
  await d1.prepare('UPDATE schools SET uniauth_id = ?, uniauth_active = 1 WHERE id = ?').bind(uniauthIdOf(school), school).run();
  await bumpVersion(testEnv(), SCHOOL_LINKS_NS);
  return school;
}

export function staffDirectory(overrides: Partial<Env> = {}) {
  const grants = new Map<string, { school: string; job: Job }[]>();
  const dormant = new Set<string>();
  /** Every account asked about, in order. */
  const asked: string[] = [];
  let down = false;
  const rpc = {
    getStaffScopes: ({ userId }: { userId: string }) => {
      asked.push(userId);
      if (down) return Promise.reject(new Error('no answer'));
      const data: UniAuthStaffScopes = { dormant: dormant.has(userId), roles: [], permissions: {} };
      for (const g of data.dormant ? [] : (grants.get(userId) ?? [])) {
        data.roles.push({ role: g.job, scopeType: 'school', scopeValue: uniauthIdOf(g.school) });
        for (const permission of JOBS[g.job]) {
          const scope = (data.permissions[permission] ??= { global: false, regions: [], schools: [] });
          scope.schools.push(uniauthIdOf(g.school));
        }
      }
      return Promise.resolve({ ok: true as const, data });
    },
  };
  return {
    env: testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: rpc as unknown as UniAuthRpc, ...overrides }),
    asked,
    grant: (user: { id: string }, school: string, job: Job) => grants.set(user.id, [...(grants.get(user.id) ?? []), { school, job }]),
    revoke: (user: { id: string }) => grants.delete(user.id),
    sleep: (user: { id: string }) => dormant.add(user.id),
    silence: () => (down = true),
  };
}
