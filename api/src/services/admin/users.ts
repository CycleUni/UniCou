/**
 * Platform admin (SDD §9.2 admin, A-07): list users, approve teachers, ban/deactivate, read audit.
 * Admins do NOT get course permissions. Bans take effect immediately: token_version is bumped and all
 * refresh families are revoked in the same batch.
 */
import type { Env } from '../../env';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import type { AdminScope, GlobalRole, UserRow } from '../accounts/users';
import { enqueueEmail } from '../notify/enqueue';
import { auditStmt, type RequestMeta } from './audit';

const toAdminUser = (u: UserRow & { id: string }) => ({
  id: u.id,
  email: u.email,
  display_name: u.display_name,
  role: u.role,
  admin_scope: u.admin_scope,
  teacher_status: u.teacher_status,
  is_active: u.is_active === 1,
  is_banned: u.is_banned === 1,
  activated: u.activated_at !== null,
  created_at: u.created_at,
  updated_at: u.updated_at,
});

function likeEscape(s: string): string {
  return s.replace(/[\\%_]/g, (m) => `\\${m}`);
}

export async function listUsers(
  env: Env,
  q: {
    q?: string | undefined;
    role?: GlobalRole | undefined;
    admin_scope?: AdminScope | undefined;
    teacher_status?: string | undefined;
    cursor?: Cursor | undefined;
    limit: number;
  },
): Promise<Page<ReturnType<typeof toAdminUser>>> {
  // Newest first; cursor = (created_at, id) descending.
  const where = ['deleted_at IS NULL'];
  const args: unknown[] = [];
  if (q.role) {
    where.push('role = ?');
    args.push(q.role);
  }
  if (q.admin_scope) {
    where.push('admin_scope = ?');
    args.push(q.admin_scope);
  }
  if (q.teacher_status) {
    where.push('teacher_status = ?');
    args.push(q.teacher_status);
  }
  if (q.q) {
    const pat = `%${likeEscape(q.q.toLowerCase())}%`;
    where.push(`(email LIKE ? ESCAPE '\\' OR lower(display_name) LIKE ? ESCAPE '\\')`);
    args.push(pat, pat);
  }
  if (q.cursor) {
    where.push('(created_at < ? OR (created_at = ? AND id < ?))');
    args.push(q.cursor.k, q.cursor.k, q.cursor.id);
  }
  const { results } = await env.DB.prepare(`SELECT * FROM users WHERE ${where.join(' AND ')} ORDER BY created_at DESC, id DESC LIMIT ?`)
    .bind(...args, q.limit + 1)
    .all<UserRow>();
  return toPage(results, q.limit, (u) => u.created_at, toAdminUser);
}

export async function updateUser(
  env: Env,
  actor: { id: string; scope: AdminScope },
  userId: string,
  input: {
    expected_updated_at: number;
    role?: GlobalRole | undefined;
    admin_scope?: AdminScope | undefined;
    teacher_status?: 'none' | 'pending' | 'approved' | undefined;
    is_banned?: boolean | undefined;
    is_active?: boolean | undefined;
  },
  meta: RequestMeta,
) {
  const actorId = actor.id;
  if (userId === actorId) throw new AppError('admin.errSelfModify');
  const before = await env.DB.prepare(`SELECT * FROM users WHERE id = ? AND deleted_at IS NULL`).bind(userId).first<UserRow>();
  if (before === null) throw new AppError('common.errNotFound');
  // School admins manage ordinary accounts only: never other admins, never admin grants or scopes (docs/04-admin.md §2).
  if (actor.scope === 'school') {
    if (before.role === 'admin' || input.role === 'admin' || input.admin_scope !== undefined)
      throw new AppError('admin.errForbiddenTarget');
  }

  // A-07: approving a teacher application also grants the teacher role unless a role is given explicitly.
  const role = input.role ?? (input.teacher_status === 'approved' && before.role === 'student' ? 'teacher' : undefined);
  const t = now();
  const update = env.DB.prepare(
    `UPDATE users SET role = COALESCE(?, role), admin_scope = COALESCE(?, admin_scope), teacher_status = COALESCE(?, teacher_status),
            is_banned = COALESCE(?, is_banned), is_active = COALESCE(?, is_active), updated_at = ?
      WHERE id = ? AND updated_at = ? AND deleted_at IS NULL`,
  ).bind(
    role ?? null,
    input.admin_scope ?? null,
    input.teacher_status ?? null,
    input.is_banned === undefined ? null : Number(input.is_banned),
    input.is_active === undefined ? null : Number(input.is_active),
    t,
    userId,
    input.expected_updated_at,
  );
  // Role changes need no revocation: auth re-reads the role on every request. Bans and deactivation
  // additionally kill every session so refresh tokens die too.
  const losesAccess = input.is_banned === true || input.is_active === false;
  const changes = {
    role,
    admin_scope: input.admin_scope,
    teacher_status: input.teacher_status,
    is_banned: input.is_banned,
    is_active: input.is_active,
  };
  // The session revocations are guarded by `updated_at = t`, so they only apply if the optimistic UPDATE did.
  const results = await env.DB.batch([
    update,
    ...(losesAccess
      ? [
          env.DB.prepare(`UPDATE users SET token_version = token_version + 1 WHERE id = ? AND updated_at = ?`).bind(userId, t),
          env.DB.prepare(
            `UPDATE refresh_tokens SET revoked_at = ? WHERE user_id = ? AND revoked_at IS NULL AND EXISTS (SELECT 1 FROM users WHERE id = ? AND updated_at = ?)`,
          ).bind(t, userId, userId, t),
        ]
      : []),
  ]);
  if ((results[0]?.meta.changes ?? 0) === 0) throw new AppError('common.errConflict', { extra: { current_updated_at: before.updated_at } });
  await auditStmt(env, { actorId, action: 'admin.user_update', targetType: 'user', targetId: userId, details: changes, ...meta }).run();
  if (input.teacher_status === 'approved' && before.teacher_status !== 'approved') await enqueueEmail(env, 'teacher_approved', userId);
  const after = await env.DB.prepare(`SELECT * FROM users WHERE id = ?`).bind(userId).first<UserRow>();
  if (after === null) throw new AppError('common.errNotFound');
  return toAdminUser(after);
}

interface AuditRow {
  id: string;
  actor_id: string | null;
  course_id: string | null;
  action: string;
  target_type: string | null;
  target_id: string | null;
  details_json: string | null;
  request_id: string | null;
  created_at: number;
}

export async function listAudit(
  env: Env,
  q: { actor?: string | undefined; course?: string | undefined; cursor?: Cursor | undefined; limit: number },
) {
  const where: string[] = [];
  const args: unknown[] = [];
  if (q.actor) {
    where.push('actor_id = ?');
    args.push(q.actor);
  }
  if (q.course) {
    where.push('course_id = ?');
    args.push(q.course);
  }
  if (q.cursor) {
    where.push('(created_at < ? OR (created_at = ? AND id < ?))');
    args.push(q.cursor.k, q.cursor.k, q.cursor.id);
  }
  const { results } = await env.DB.prepare(
    `SELECT * FROM audit_events ${where.length ? `WHERE ${where.join(' AND ')}` : ''} ORDER BY created_at DESC, id DESC LIMIT ?`,
  )
    .bind(...args, q.limit + 1)
    .all<AuditRow>();
  return toPage(
    results,
    q.limit,
    (r) => r.created_at,
    (r) => ({
      id: r.id,
      actor_id: r.actor_id,
      course_id: r.course_id,
      action: r.action,
      target_type: r.target_type,
      target_id: r.target_id,
      details: r.details_json === null ? null : (JSON.parse(r.details_json) as unknown),
      request_id: r.request_id,
      created_at: r.created_at,
    }),
  );
}
