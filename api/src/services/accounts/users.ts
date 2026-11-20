/** User lookups shared by auth middleware and account services. */
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';

export type GlobalRole = 'student' | 'ta' | 'teacher' | 'admin';

export interface AuthUser {
  id: string;
  role: GlobalRole;
  isActive: boolean;
  isBanned: boolean;
  tokenVersion: number;
}

/** Per-request re-read (SDD §6.6). Soft-deleted users are treated as absent. D1 failure → 503. */
export async function loadAuthUser(env: Env, id: string): Promise<AuthUser | null> {
  let row: { id: string; role: GlobalRole; is_active: number; is_banned: number; token_version: number } | null;
  try {
    row = await env.DB.prepare(`SELECT id, role, is_active, is_banned, token_version FROM users WHERE id = ? AND deleted_at IS NULL`)
      .bind(id)
      .first();
  } catch (e) {
    throw new AppError('common.errUnavailable', { cause: e });
  }
  if (row === null) return null;
  return { id: row.id, role: row.role, isActive: row.is_active === 1, isBanned: row.is_banned === 1, tokenVersion: row.token_version };
}

export interface UserRow {
  id: string;
  email: string;
  password_hash: string | null;
  password_params: string | null;
  display_name: string;
  default_student_no: string | null;
  role: GlobalRole;
  teacher_status: 'none' | 'pending' | 'approved';
  is_active: number;
  is_banned: number;
  token_version: number;
  email_verified_at: number | null;
  activated_at: number | null;
  locale: 'zh-TW' | 'en';
  created_at: number;
  updated_at: number;
}

export function normaliseEmail(email: string): string {
  return email.trim().toLowerCase();
}

export async function findUserByEmail(env: Env, email: string): Promise<UserRow | null> {
  return env.DB.prepare(`SELECT * FROM users WHERE email = ? AND deleted_at IS NULL`).bind(normaliseEmail(email)).first<UserRow>();
}

export async function findUserById(env: Env, id: string): Promise<UserRow | null> {
  return env.DB.prepare(`SELECT * FROM users WHERE id = ? AND deleted_at IS NULL`).bind(id).first<UserRow>();
}

/** Public profile shape (GET /me, login responses). */
export function toMe(u: UserRow) {
  return {
    id: u.id,
    email: u.email,
    display_name: u.display_name,
    role: u.role,
    teacher_status: u.teacher_status,
    locale: u.locale,
    default_student_no: u.default_student_no,
    email_verified: u.email_verified_at !== null,
  };
}
