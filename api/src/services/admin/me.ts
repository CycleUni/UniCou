/** GET /admin/me (docs/04-admin.md §4): who the caller is as an administrator, for the console to draw from. */
import { asc } from 'drizzle-orm';
import { createDb, schools } from '../../db';
import type { Env } from '../../env';
import { inList } from '../../lib/sql';
import type { AdminAccess } from '../../middleware/adminAccess';
import { SCHOOL_PERMISSIONS } from './staff';

export async function adminMe(env: Env, access: AdminAccess) {
  if (access.platform) return { platform: true, super: access.super, schools: [] };
  const rows = await createDb(env.UNICOU_DB)
    .select({ id: schools.id, name: schools.name, uniauth_id: schools.uniauthId })
    .from(schools)
    .where(inList(schools.id, [...access.schools.keys()]))
    .orderBy(asc(schools.name), asc(schools.id));
  return {
    platform: false,
    super: false,
    schools: rows.map((s) => ({ ...s, permissions: SCHOOL_PERMISSIONS.filter((p) => access.schools.get(s.id)?.has(p)) })),
  };
}
