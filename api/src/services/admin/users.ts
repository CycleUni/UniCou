/**
 * Platform admin (SDD §9.2 admin): list users, set roles, ban/deactivate, read audit. Teacher applications (A-07) are
 * reviewed in services/accounts/teacherApplications.ts.
 * Admins do NOT get course permissions. Bans take effect immediately: token_version is bumped and all
 * refresh families are revoked in the same batch.
 */
import { and, desc, eq, exists, isNull, lt, notExists, or, sql, type SQL } from 'drizzle-orm';
import {
  auditEvents,
  createDb,
  deviceTokens,
  guests,
  refreshTokens,
  schools,
  selfTeachers,
  users,
  type Database,
  runBatch,
  writtenRows,
} from '../../db';
import type { Env } from '../../env';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { findUserById, type AdminScope, type GlobalRole } from '../accounts/users';
import { setAutoTeacherBlocked } from '../accounts/schoolIdentity';
import { closePendingApplication } from '../accounts/teacherApplications';
import { uniauthEnabled } from '../accounts/uniauth';
import { kickUserLiveIfOpen } from '../live/homePresence';
import { setUserSchool } from '../schools/schools';
import { audit, type RequestMeta } from './audit';
import { assertAdministersNothing } from './staff';

type AdminUserRow = {
  id: string;
  email: string;
  display_name: string;
  role: GlobalRole;
  admin_scope: AdminScope;
  school_id: string | null;
  school_name: string | null;
  is_active: boolean;
  is_banned: boolean;
  activated_at: number | null;
  google_id: string | null;
  created_at: number;
  updated_at: number;
};

/** `email` is null unless the caller may see addresses and asked to (`listUsers.byEmail`). */
const toAdminUser = (u: AdminUserRow, withEmail: boolean) => ({
  id: u.id,
  email: withEmail ? u.email : null,
  display_name: u.display_name,
  role: u.role,
  admin_scope: u.admin_scope,
  school: u.school_id === null ? null : { id: u.school_id, name: u.school_name ?? '' },
  is_active: u.is_active,
  is_banned: u.is_banned,
  activated: u.activated_at !== null,
  google_linked: u.google_id !== null,
  created_at: u.created_at,
  updated_at: u.updated_at,
});

function likeEscape(s: string): string {
  return s.replace(/[\\%_]/g, (m) => `\\${m}`);
}

/** `users u LEFT JOIN schools s` with only the columns needed by `toAdminUser`. */
function adminUserQuery(db: Database) {
  return db
    .select({
      id: users.id,
      email: users.email,
      display_name: users.displayName,
      role: users.role,
      admin_scope: users.adminScope,
      school_id: users.schoolId,
      school_name: schools.name,
      is_active: users.isActive,
      is_banned: users.isBanned,
      activated_at: users.activatedAt,
      google_id: sql<string | null>`(SELECT subject FROM user_identities WHERE user_id = ${users.id} AND provider = 'google')`,
      created_at: users.createdAt,
      updated_at: users.updatedAt,
    })
    .from(users)
    .leftJoin(schools, eq(schools.id, users.schoolId));
}

export async function listUsers(
  env: Env,
  q: {
    q?: string | undefined;
    role?: GlobalRole | undefined;
    admin_scope?: AdminScope | undefined;
    school_id?: string | undefined;
    /** Whether e-mail addresses are returned and `q` may match them (otherwise: null, and id, name and school name). */
    byEmail?: boolean | undefined;
    cursor?: Cursor | undefined;
    limit: number;
  },
): Promise<Page<ReturnType<typeof toAdminUser>>> {
  // Newest first; cursor = (created_at, id) descending.
  // Public-play guests are not accounts anyone manages.
  const db = createDb(env.UNICOU_DB);
  const where: (SQL | undefined)[] = [
    isNull(users.deletedAt),
    notExists(
      db
        .select({ one: sql`1` })
        .from(guests)
        .where(eq(guests.id, users.id)),
    ),
  ];
  if (q.role) where.push(eq(users.role, q.role));
  if (q.admin_scope) where.push(eq(users.adminScope, q.admin_scope));
  if (q.school_id) where.push(eq(users.schoolId, q.school_id));
  if (q.q) {
    const pat = `%${likeEscape(q.q.toLowerCase())}%`;
    const byEmail = q.byEmail ? sql`${users.email} LIKE ${pat} ESCAPE '\\' OR ` : sql``;
    where.push(
      sql`(${byEmail}${users.id} = ${q.q.toLowerCase()} OR lower(${users.displayName}) LIKE ${pat} ESCAPE '\\' OR lower(${schools.name}) LIKE ${pat} ESCAPE '\\')`,
    );
  }
  if (q.cursor) {
    const { k, id } = q.cursor;
    where.push(or(lt(users.createdAt, sql`${k}`), and(eq(users.createdAt, sql`${k}`), lt(users.id, id))));
  }
  const results = await adminUserQuery(db)
    .where(and(...where))
    .orderBy(desc(users.createdAt), desc(users.id))
    .limit(q.limit + 1);
  return toPage(
    results,
    q.limit,
    (u) => u.created_at,
    (u) => toAdminUser(u, q.byEmail === true),
  );
}

/** GET /admin/users/{id}; an account outside a school admin's school is 404 like a missing one. */
export async function getAdminUser(env: Env, userId: string, schoolId: string | null) {
  const [row] = await adminUserQuery(createDb(env.UNICOU_DB))
    .where(and(eq(users.id, userId), isNull(users.deletedAt), schoolId === null ? undefined : eq(users.schoolId, schoolId)))
    .limit(1);
  if (!row) throw new AppError('common.errNotFound');
  return toAdminUser(row, false);
}

export async function updateUser(
  env: Env,
  /** `schoolId`: the school a school's administrator is confined to (null for platform admins, who reach every school). */
  actor: { id: string; super: boolean; schoolId: string | null; noAdmins?: boolean },
  userId: string,
  input: {
    expected_updated_at: number;
    role?: GlobalRole | undefined;
    admin_scope?: AdminScope | undefined;
    school_id?: string | null | undefined;
    is_banned?: boolean | undefined;
    is_active?: boolean | undefined;
  },
  meta: RequestMeta,
) {
  const actorId = actor.id;
  if (userId === actorId) throw new AppError('admin.errSelfModify');
  const before = await findUserById(env, userId);
  // A school admin sees nobody outside their school, so those accounts are 404 like missing ones (docs/04-admin.md §2).
  const confined = actor.schoolId;
  if (before === null || (confined !== null && before.school_id !== confined)) throw new AppError('common.errNotFound');
  if (actor.noAdmins === true && before.role === 'admin') throw new AppError('admin.errForbiddenTarget');
  // School admins manage ordinary accounts only: never other admins, never admin grants or scopes (docs/04-admin.md §2).
  if (confined !== null) {
    if (before.role === 'admin' || input.role === 'admin' || input.admin_scope !== undefined || input.school_id !== undefined)
      throw new AppError('admin.errForbiddenTarget');
    // Who administers a school is UniAuth's to say: ask about this target too.
    if (uniauthEnabled(env)) await assertAdministersNothing(env, userId);
  }

  // Platform and super admins are made and unmade by a super admin only (docs/04-admin.md §2): a platform admin neither
  // touches such an account nor turns anyone into one (a role change to admin without a scope would default to platform).
  if (!actor.super) {
    const top = (role: GlobalRole, scope: AdminScope) => role === 'admin' && scope !== 'school';
    if (top(before.role, before.admin_scope) || top(input.role ?? before.role, input.admin_scope ?? before.admin_scope))
      throw new AppError('admin.errForbiddenTarget');
  }

  // With UniAuth a school's administrators are granted there. One left over from before stays, and can be turned back.
  const schoolAdmin = (role: GlobalRole, scope: AdminScope) => role === 'admin' && scope === 'school';
  if (
    uniauthEnabled(env) &&
    !schoolAdmin(before.role, before.admin_scope) &&
    schoolAdmin(input.role ?? before.role, input.admin_scope ?? before.admin_scope)
  )
    throw new AppError('admin.errRolesInUniauth');

  if (before.updated_at !== input.expected_updated_at)
    throw new AppError('common.errConflict', { extra: { current_updated_at: before.updated_at } });
  // May refuse (400 fields.school_id) when the user's own courses would stop fitting the new school's table. Done before the
  // optimistic UPDATE below, which bumps updated_at itself.
  if (input.school_id !== undefined) await setUserSchool(env, userId, input.school_id, { touch: false, by: 'admin' });

  const role = input.role;
  const losesAccess = input.is_banned === true || input.is_active === false;
  const homePresence = losesAccess
    ? (await createDb(env.UNICOU_DB).select({ homeLiveUntil: users.homeLiveUntil }).from(users).where(eq(users.id, userId)).limit(1))[0]
        ?.homeLiveUntil
    : null;
  const t = now();
  const db = createDb(env.UNICOU_DB);
  // Undefined fields are left out of SET (the old COALESCE(?, col) keeps the current value).
  const update = db
    .update(users)
    .set({
      role,
      adminScope: input.admin_scope,
      isBanned: input.is_banned,
      isActive: input.is_active,
      ...(losesAccess ? { homeLiveUntil: null } : {}),
      updatedAt: t,
    })
    .where(
      and(
        eq(users.id, userId),
        eq(users.updatedAt, input.expected_updated_at),
        isNull(users.deletedAt),
        // Re-checked in the write: the account may have changed school since it was read.
        confined === null ? undefined : eq(users.schoolId, confined),
      ),
    );
  // Role changes need no revocation: auth re-reads the role on every request. Bans and deactivation
  // additionally kill every session so refresh tokens die too, and forget the account's devices.
  const changes = {
    role,
    admin_scope: input.admin_scope,
    school_id: input.school_id,
    is_banned: input.is_banned,
    is_active: input.is_active,
  };
  // An admin's word on the role, whatever it is, leaves nothing to prove (SDD §22.108); like the revocations only if the UPDATE applied.
  const settle =
    role === undefined
      ? []
      : [
          db.delete(selfTeachers).where(
            and(
              eq(selfTeachers.userId, userId),
              exists(
                db
                  .select({ one: sql`1` })
                  .from(users)
                  .where(and(eq(users.id, userId), eq(users.updatedAt, t))),
              ),
            ),
          ),
        ];
  // The session revocations are guarded by `updated_at = t`, so they only apply if the optimistic UPDATE did.
  const [res] = losesAccess
    ? await runBatch(db, [
        update,
        db
          .update(users)
          .set({ tokenVersion: sql`${users.tokenVersion} + 1` })
          .where(and(eq(users.id, userId), eq(users.updatedAt, t))),
        db
          .update(refreshTokens)
          .set({ revokedAt: t })
          .where(
            and(
              eq(refreshTokens.userId, userId),
              isNull(refreshTokens.revokedAt),
              exists(
                db
                  .select({ one: sql`1` })
                  .from(users)
                  .where(and(eq(users.id, userId), eq(users.updatedAt, t))),
              ),
            ),
          ),
        // A banned or deactivated account gets no more pushes; its devices register again if it is restored.
        db.delete(deviceTokens).where(
          and(
            eq(deviceTokens.userId, userId),
            exists(
              db
                .select({ one: sql`1` })
                .from(users)
                .where(and(eq(users.id, userId), eq(users.updatedAt, t))),
            ),
          ),
        ),
        ...settle,
      ])
    : await runBatch(db, [update, ...settle]);
  if (writtenRows(res) === 0) throw new AppError('common.errConflict', { extra: { current_updated_at: before.updated_at } });
  if (losesAccess) await kickUserLiveIfOpen(env, userId, homePresence, 4003);
  const schoolId = before.school_id ?? input.school_id ?? null;
  await audit(env, { actorId, action: 'admin.user_update', targetType: 'user', targetId: userId, details: changes, ...meta, schoolId });
  // SDD §22.33: an admin setting the role decides any pending teacher application (approved when it is teacher); a ban
  // or deactivation closes it.
  if (role !== undefined && role !== 'student')
    await closePendingApplication(env, userId, { outcome: role === 'teacher' ? 'approved' : 'withdrawn', via: 'admin', actorId });
  else if (losesAccess) await closePendingApplication(env, userId, { outcome: 'withdrawn', via: 'ban', actorId });
  // SDD §22.42: taking the teacher role away must not be undone by the next school sign-in; giving it clears that.
  if (uniauthEnabled(env) && role !== undefined && (role === 'teacher' || before.role === 'teacher'))
    await setAutoTeacherBlocked(env, userId, role !== 'teacher');
  const [after] = await adminUserQuery(db).where(eq(users.id, userId)).limit(1);
  if (!after) throw new AppError('common.errNotFound');
  return toAdminUser(after, false);
}

interface AuditRow {
  id: string;
  actor_id: string | null;
  actor_name: string | null;
  course_id: string | null;
  action: string;
  target_type: string | null;
  target_id: string | null;
  details_json: string | null;
  created_at: number;
}

export async function listAudit(
  env: Env,
  q: { actor?: string | undefined; course?: string | undefined; cursor?: Cursor | undefined; limit: number },
  /** Only that school's rows (null = every row). Neither the address nor the browser a row holds is ever answered. */
  schoolId: string | null,
) {
  const where: (SQL | undefined)[] = [];
  if (schoolId !== null) where.push(eq(auditEvents.schoolId, schoolId));
  if (q.actor) where.push(eq(auditEvents.actorId, q.actor));
  if (q.course) where.push(eq(auditEvents.courseId, q.course));
  if (q.cursor) {
    const { k, id } = q.cursor;
    where.push(or(lt(auditEvents.createdAt, sql`${k}`), and(eq(auditEvents.createdAt, sql`${k}`), lt(auditEvents.id, id))));
  }
  const results: AuditRow[] = await createDb(env.UNICOU_DB)
    .select({
      id: auditEvents.id,
      actor_id: auditEvents.actorId,
      actor_name: users.displayName,
      course_id: auditEvents.courseId,
      action: auditEvents.action,
      target_type: auditEvents.targetType,
      target_id: auditEvents.targetId,
      details_json: auditEvents.detailsJson,
      created_at: auditEvents.createdAt,
    })
    .from(auditEvents)
    .leftJoin(users, eq(users.id, auditEvents.actorId))
    .where(where.length ? and(...where) : undefined)
    .orderBy(desc(auditEvents.createdAt), desc(auditEvents.id))
    .limit(q.limit + 1);
  return toPage(
    results,
    q.limit,
    (r) => r.created_at,
    (r) => ({
      id: r.id,
      actor_id: r.actor_id,
      actor_name: r.actor_name ?? null,
      course_id: r.course_id,
      action: r.action,
      target_type: r.target_type,
      target_id: r.target_id,
      details: r.details_json === null ? null : (JSON.parse(r.details_json) as unknown),
      created_at: r.created_at,
    }),
  );
}
