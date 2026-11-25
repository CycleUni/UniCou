/** User lookups shared by auth middleware and account services. */
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { parsePeriods, type Period, readSchoolTable, resolvePeriods } from '../periods/periods';

export type GlobalRole = 'student' | 'ta' | 'teacher' | 'admin';

export type AdminScope = 'platform' | 'school';

export interface AuthUser {
  id: string;
  role: GlobalRole;
  adminScope: AdminScope;
  /** The school the user belongs to (migration 0001); a school admin manages this one. */
  schoolId: string | null;
  isActive: boolean;
  isBanned: boolean;
  tokenVersion: number;
}

/** Per-request re-read (SDD §6.6). Soft-deleted users are treated as absent. D1 failure → 503. */
export async function loadAuthUser(env: Env, id: string): Promise<AuthUser | null> {
  let row: {
    id: string;
    role: GlobalRole;
    admin_scope: AdminScope;
    school_id: string | null;
    is_active: number;
    is_banned: number;
    token_version: number;
  } | null;
  try {
    row = await env.DB.prepare(
      `SELECT id, role, admin_scope, school_id, is_active, is_banned, token_version FROM users WHERE id = ? AND deleted_at IS NULL`,
    )
      .bind(id)
      .first();
  } catch (e) {
    throw new AppError('common.errUnavailable', { cause: e });
  }
  if (row === null) return null;
  return {
    id: row.id,
    role: row.role,
    adminScope: row.admin_scope,
    schoolId: row.school_id,
    isActive: row.is_active === 1,
    isBanned: row.is_banned === 1,
    tokenVersion: row.token_version,
  };
}

export interface UserRow {
  id: string;
  email: string;
  password_hash: string | null;
  password_params: string | null;
  display_name: string;
  default_student_no: string | null;
  role: GlobalRole;
  admin_scope: AdminScope;
  teacher_status: 'none' | 'pending' | 'approved';
  is_active: number;
  is_banned: number;
  token_version: number;
  email_verified_at: number | null;
  activated_at: number | null;
  locale: 'zh-TW' | 'en';
  notify_prefs_json: string | null;
  periods_json: string | null;
  school_id: string | null;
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

/**
 * S-AUTH-02 push preferences, one switch per push trigger (D-18: announcements and question opening; attendance
 * never pushes). Missing keys = on; keys no longer listed (the old `attendance_open`) are dropped on read.
 */
export const NOTIFY_PREF_KEYS = ['announcement', 'activity_open'] as const;
export type NotifyPrefs = Record<(typeof NOTIFY_PREF_KEYS)[number], boolean>;

export function parseNotifyPrefs(raw: string | null): NotifyPrefs {
  let stored: Record<string, unknown> = {};
  if (raw !== null) {
    try {
      const v: unknown = JSON.parse(raw);
      if (v !== null && typeof v === 'object') stored = v as Record<string, unknown>;
    } catch {
      // corrupt value → defaults
    }
  }
  return Object.fromEntries(NOTIFY_PREF_KEYS.map((k) => [k, stored[k] !== false])) as NotifyPrefs;
}

/**
 * Public profile shape (GET /me, PATCH /me, login responses). `periods` is the user's effective class-period
 * table (personal → school level → built-in, SDD §22.10); `schoolTable` is the school-level table (readSchoolTable) and
 * `school` the school the user chose (null = none).
 */
export function toMe(u: UserRow, schoolTable: Period[] | null, schoolName: string | null) {
  return {
    id: u.id,
    email: u.email,
    display_name: u.display_name,
    role: u.role,
    admin_scope: u.admin_scope,
    teacher_status: u.teacher_status,
    locale: u.locale,
    default_student_no: u.default_student_no,
    email_verified: u.email_verified_at !== null,
    notify_prefs: parseNotifyPrefs(u.notify_prefs_json),
    school: u.school_id === null ? null : { id: u.school_id, name: schoolName ?? '' },
    periods: resolvePeriods(parsePeriods(u.periods_json), 'user', schoolTable),
  };
}

export async function loadMe(env: Env, u: UserRow) {
  const school = await readSchoolTable(env, u.school_id);
  return toMe(u, school.periods, school.name);
}
