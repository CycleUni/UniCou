/**
 * School administrators as UniAuth knows them (AUTH_BACKEND=uniauth; docs/04-admin.md §2). Grants are asked for when they are
 * used and never cached. The only thing cached is which school here a UniAuth school id means: that is no authorisation.
 */
import { isNotNull } from 'drizzle-orm';
import { createDb, schools } from '../../db';
import type { Env } from '../../env';
import { cached } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { log } from '../../lib/log';
import { HOUR } from '../../lib/time';
import type { UniAuthStaffScopes } from '../../lib/uniauth';
import { callAuth } from '../../lib/uniauthCall';

/** UniCou's permissions of a school's administrator, as UniAuth names them (its services/staff.ts). */
export const SCHOOL_PERMISSIONS = [
  'unicou.school.view',
  'unicou.school.sources',
  'unicou.school.import',
  'unicou.school.teaching',
  'unicou.school.audit',
] as const;
export type SchoolPermission = (typeof SCHOOL_PERMISSIONS)[number];

/** Bumped wherever a school is linked to the shared registry or unlinked, created or deleted. */
export const SCHOOL_LINKS_NS = 'school-links';

/** 503 common.errUnavailable without an answer: no access is ever assumed. */
export async function staffScopes(env: Env, userId: string): Promise<UniAuthStaffScopes> {
  const r = await callAuth(() => env.UNICOU_AUTH.getStaffScopes({ userId }), { name: 'getStaffScopes' });
  if (r.ok) return r.data;
  log('error', { msg: 'uniauth.staff_scopes_refused', code: r.code });
  throw new AppError('common.errUnavailable');
}

/** The permissions held per school, under UniAuth's school ids. Global and region grants give nothing here. */
export function permissionsBySchool(scopes: UniAuthStaffScopes): Map<string, Set<SchoolPermission>> {
  const out = new Map<string, Set<SchoolPermission>>();
  for (const permission of SCHOOL_PERMISSIONS) {
    for (const school of scopes.permissions[permission]?.schools ?? []) {
      out.set(school, (out.get(school) ?? new Set()).add(permission));
    }
  }
  return out;
}

/** UniAuth school id → school id here. */
export function schoolLinks(env: Env): Promise<Record<string, string>> {
  return cached(env, SCHOOL_LINKS_NS, 'all', HOUR / 1000, async () => {
    const rows = await createDb(env.UNICOU_DB)
      .select({ id: schools.id, uniauthId: schools.uniauthId })
      .from(schools)
      .where(isNotNull(schools.uniauthId));
    return Object.fromEntries(rows.map((r) => [r.uniauthId ?? '', r.id]));
  });
}

/**
 * A school's administrator changes no account of anybody who administers a school, dormant or not (403
 * admin.errForbiddenTarget). Platform admins are told apart by the account's own role, by the caller.
 */
export async function assertAdministersNothing(env: Env, userId: string): Promise<void> {
  const scopes = await staffScopes(env, userId);
  if (scopes.dormant || permissionsBySchool(scopes).size > 0) throw new AppError('admin.errForbiddenTarget');
}
