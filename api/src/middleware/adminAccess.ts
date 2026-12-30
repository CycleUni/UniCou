/**
 * Who may use /admin, and for which school (docs/04-admin.md §2). `resolveAdminAccess` runs once per request after the sign-in
 * check; every route then declares what it needs with `adminRoute`, and hands its services `schoolOf(c)`.
 *  - Platform and super admins: from the account's own row; UniAuth is never asked for them.
 *  - AUTH_BACKEND=uniauth: a school's administrators are those UniAuth says, asked on every request, whatever users.role says.
 *  - Local accounts: admin_scope='school' is an owner of users.school_id.
 */
import type { Context, MiddlewareHandler } from 'hono';
import type { AppEnv, Env } from '../env';
import { AppError } from '../lib/errors';
import { uniauthEnabled } from '../services/accounts/uniauth';
import { permissionsBySchool, SCHOOL_PERMISSIONS, type SchoolPermission, schoolLinks, staffScopes } from '../services/admin/staff';
import { type AuthContext, getAuth } from './auth';

export type { SchoolPermission };

export type AdminAccess =
  { platform: true; super: boolean } | { platform: false; schools: ReadonlyMap<string, ReadonlySet<SchoolPermission>> };

/** 'any': every administrator, whatever the job; no school is chosen. */
export type AdminNeed = SchoolPermission | 'platform' | 'super' | 'any';

async function accessFor(env: Env, auth: AuthContext): Promise<AdminAccess> {
  if (auth.role === 'admin' && auth.adminScope !== 'school') return { platform: true, super: auth.adminScope === 'super' };
  if (!uniauthEnabled(env)) {
    if (auth.role !== 'admin') throw new AppError('common.errForbidden');
    if (auth.schoolId === null) throw new AppError('admin.errNoSchool');
    return { platform: false, schools: new Map([[auth.schoolId, new Set(SCHOOL_PERMISSIONS)]]) };
  }
  // An exam's browser and an AI tool never act as a school's administrator.
  if (auth.exam !== null || auth.mcp !== null) throw new AppError('common.errForbidden');
  const scopes = await staffScopes(env, auth.userId);
  // Roles held, but the account only signs in with a password: the same way out as the second-factor gate's.
  if (scopes.dormant) throw new AppError('auth.errSecondFactorRequired', { extra: { via: 'account_center' } });
  const granted = permissionsBySchool(scopes);
  const links = granted.size === 0 ? {} : await schoolLinks(env);
  const schools = new Map<string, Set<SchoolPermission>>();
  for (const [uniauthId, permissions] of granted) {
    const id = links[uniauthId];
    if (id !== undefined) schools.set(id, permissions);
  }
  if (schools.size === 0) throw new AppError('common.errForbidden');
  return { platform: false, schools };
}

export const resolveAdminAccess = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  c.set('adminAccess', await accessFor(c.env, getAuth(c)));
  await next();
};

export function accessOf(c: Context<AppEnv>): AdminAccess {
  const access = c.get('adminAccess');
  if (access === undefined) throw new AppError('common.errForbidden');
  return access;
}

/** The one school a school's administrator's request is about; null for platform admins, who are confined to none. */
export function schoolOf(c: Context<AppEnv>): string | null {
  const school = c.get('adminSchool');
  // Not a route that chose one: refuse rather than reach every school.
  if (school === undefined) throw new AppError('common.errForbidden');
  return school;
}

/** Whether the request may also do what [permission] covers, in its school. */
export function adminMay(c: Context<AppEnv>, permission: SchoolPermission): boolean {
  const access = accessOf(c);
  if (access.platform) return true;
  const school = schoolOf(c);
  return school !== null && access.schools.get(school)?.has(permission) === true;
}

/** The path's :schoolId, else ?school_id, else the only school there is. */
function chooseSchool(c: Context<AppEnv>, schools: ReadonlyMap<string, unknown>): string {
  const path = c.req.param('schoolId');
  const query = c.req.query('school_id');
  if ((path !== undefined && !schools.has(path)) || (query !== undefined && !schools.has(query)))
    throw new AppError('admin.errForbiddenTarget');
  if (path !== undefined) {
    if (query !== undefined && query !== path)
      throw new AppError('common.errValidation', { extra: { fields: { school_id: 'common.validation.invalid_value' } } });
    return path;
  }
  if (query !== undefined) return query;
  const [only, another] = schools.keys();
  if (only === undefined || another !== undefined) throw new AppError('admin.errSchoolRequired');
  return only;
}

/** What a route needs. Every /admin route has one (test/authz/adminRoutes.test.ts reads the tag). */
export function adminRoute(need: AdminNeed): MiddlewareHandler<AppEnv> & { adminNeed: AdminNeed } {
  const guard: MiddlewareHandler<AppEnv> = async (c, next) => {
    const access = accessOf(c);
    let school: string | null = null;
    if (access.platform) {
      if (need === 'super' && !access.super) throw new AppError('common.errForbidden');
    } else {
      if (need === 'platform' || need === 'super') throw new AppError('common.errForbidden');
      if (need !== 'any') {
        school = chooseSchool(c, access.schools);
        if (!access.schools.get(school)?.has(need)) throw new AppError('common.errForbidden');
      }
    }
    c.set('adminSchool', school);
    await next();
  };
  return Object.assign(guard, { adminNeed: need });
}
