/** User lookups shared by auth middleware and account services. */
import { and, eq, isNull, sql } from 'drizzle-orm';
import { createDb, users, type Database } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { parsePeriods, type Period, readSchoolTable, resolvePeriods } from '../periods/periods';
import { effectiveAuthority, rowToMirror, type Mirror } from './standing';

export type GlobalRole = 'student' | 'ta' | 'teacher' | 'admin';

export type AdminScope = 'platform' | 'school';

export type TimetableVisibility = 'private' | 'friends' | 'public';

export interface AuthUser {
  id: string;
  role: GlobalRole;
  adminScope: AdminScope;
  /** The school the user belongs to (migration 0001); a school admin manages this one. */
  schoolId: string | null;
  isActive: boolean;
  isBanned: boolean;
  tokenVersion: number;
  /** Whether the current POLICY.TERMS_VERSION has been accepted (migration 0001). */
  termsAccepted: boolean;
  /** What UniAuth said last (migration 0003). role / adminScope / schoolId above are UniCou's own; standingGate lays UniAuth's staff powers over them. */
  mirror: Mirror;
}

/** The ua_* columns (migration 0003), snake_case as MirrorColumns names them. */
const mirrorCols = {
  ua_version: users.uaVersion,
  ua_checked_at: users.uaCheckedAt,
  ua_status: users.uaStatus,
  ua_restricted_until: users.uaRestrictedUntil,
  ua_restriction: users.uaRestriction,
  ua_staff: users.uaStaff,
  ua_terms: users.uaTerms,
  ua_token_version: users.uaTokenVersion,
};

/** When the user accepted the current POLICY.TERMS_VERSION (epoch ms), NULL if not yet. */
const termsAcceptedAt = sql<
  number | null
>`(SELECT accepted_at FROM user_consents WHERE user_id = ${users.id} AND version = ${POLICY.TERMS_VERSION})`;

/** Per-request re-read (SDD §6.6). Soft-deleted users are treated as absent. D1 failure → 503. */
export async function loadAuthUser(env: Env, id: string): Promise<AuthUser | null> {
  let row;
  try {
    [row] = await createDb(env.UNICOU_DB)
      .select({
        id: users.id,
        role: users.role,
        adminScope: users.adminScope,
        schoolId: users.schoolId,
        isActive: users.isActive,
        isBanned: users.isBanned,
        tokenVersion: users.tokenVersion,
        termsAcceptedAt,
        ...mirrorCols,
        // The platform's current terms: a scalar subquery in the same statement, so it costs no round trip.
        terms_current: sql<string | null>`(SELECT value FROM ua_state WHERE key = 'terms')`,
      })
      .from(users)
      .where(and(eq(users.id, id), isNull(users.deletedAt)))
      .limit(1);
  } catch (e) {
    throw new AppError('common.errUnavailable', { cause: e });
  }
  if (row === undefined) return null;
  const {
    termsAcceptedAt: at,
    ua_version,
    ua_checked_at,
    ua_status,
    ua_restricted_until,
    ua_restriction,
    ua_staff,
    ua_terms,
    ua_token_version,
    terms_current,
    ...rest
  } = row;
  const mirror = rowToMirror({
    ua_version,
    ua_checked_at,
    ua_status,
    ua_restricted_until,
    ua_restriction,
    ua_staff,
    ua_terms,
    ua_token_version,
    terms_current,
  });
  return { ...rest, termsAccepted: at !== null, mirror };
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
  is_active: number;
  is_banned: number;
  token_version: number;
  email_verified_at: number | null;
  activated_at: number | null;
  /** Pending invitation (never activated): expires at this time (migration 0001); NULL otherwise. */
  invite_expires_at: number | null;
  locale: 'zh-TW' | 'en';
  notify_prefs_json: string | null;
  periods_json: string | null;
  school_id: string | null;
  google_id: string | null;
  attendance_show_on_home: boolean;
  /** SDD §22.13 (migration 0001). */
  username: string | null;
  timetable_visibility: TimetableVisibility;
  friend_requests_open: boolean;
  /** When the current POLICY.TERMS_VERSION was accepted (migration 0001); NULL = not yet. */
  terms_accepted_at: number | null;
  /** The standing mirror (migration 0003); see standing.ts. */
  ua_version: number | null;
  ua_checked_at: number | null;
  ua_status: 'ok' | 'locked' | 'deleted' | null;
  ua_restricted_until: number | null;
  ua_restriction: string | null;
  ua_staff: string | null;
  ua_terms: string | null;
  ua_token_version: number | null;
  created_at: number;
  updated_at: number;
}

export function normaliseEmail(email: string): string {
  return email.trim().toLowerCase();
}

/** `SELECT users.*` in the snake_case UserRow shape (booleans read back as 0/1 by toUserRow). */
export const userRowCols = {
  id: users.id,
  email: users.email,
  password_hash: users.passwordHash,
  password_params: users.passwordParams,
  display_name: users.displayName,
  default_student_no: users.defaultStudentNo,
  role: users.role,
  admin_scope: users.adminScope,
  is_active: users.isActive,
  is_banned: users.isBanned,
  token_version: users.tokenVersion,
  email_verified_at: users.emailVerifiedAt,
  activated_at: users.activatedAt,
  invite_expires_at: users.inviteExpiresAt,
  locale: users.locale,
  notify_prefs_json: users.notifyPrefsJson,
  periods_json: users.periodsJson,
  school_id: users.schoolId,
  // The linked Google identity (user_identities, SDD §22.15); NULL = none.
  google_id: sql<string | null>`(SELECT subject FROM user_identities WHERE user_id = ${users.id} AND provider = 'google')`,
  attendance_show_on_home: users.attendanceShowOnHome,
  username: users.username,
  timetable_visibility: users.timetableVisibility,
  friend_requests_open: users.friendRequestsOpen,
  terms_accepted_at: termsAcceptedAt,
  ...mirrorCols,
  created_at: users.createdAt,
  updated_at: users.updatedAt,
};

/** Keeps the raw-SQL row shape: is_active / is_banned stay 0/1. */
export function toUserRow<T extends { is_active: boolean; is_banned: boolean }>(
  r: T,
): Omit<T, 'is_active' | 'is_banned'> & { is_active: number; is_banned: number } {
  return { ...r, is_active: r.is_active ? 1 : 0, is_banned: r.is_banned ? 1 : 0 };
}

async function findUserWhere(db: Database, where: ReturnType<typeof eq>): Promise<UserRow | null> {
  const [row] = await db
    .select(userRowCols)
    .from(users)
    .where(and(where, isNull(users.deletedAt)))
    .limit(1);
  return row ? toUserRow(row) : null;
}

export async function findUserByEmail(env: Env, email: string): Promise<UserRow | null> {
  return findUserWhere(createDb(env.UNICOU_DB), eq(users.email, normaliseEmail(email)));
}

export async function findUserById(env: Env, id: string): Promise<UserRow | null> {
  return findUserWhere(createDb(env.UNICOU_DB), eq(users.id, id));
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
    /** SDD §22.13: public handle (null until chosen) and privacy settings. */
    username: u.username,
    timetable_visibility: u.timetable_visibility,
    friend_requests_open: u.friend_requests_open,
    role: u.role,
    admin_scope: u.admin_scope,
    locale: u.locale,
    default_student_no: u.default_student_no,
    email_verified: u.email_verified_at !== null,
    /** Sign-in methods: a Google / Apple-created account has no password (no e-mail is sent, so none can be set). */
    has_password: u.password_hash !== null,
    google_linked: u.google_id !== null,
    notify_prefs: parseNotifyPrefs(u.notify_prefs_json),
    /** Default of the attendance "show on students' Home" switch: the user's last choice (migration 0001). */
    attendance_show_on_home: u.attendance_show_on_home,
    school: u.school_id === null ? null : { id: u.school_id, name: schoolName ?? '' },
    periods: resolvePeriods(parsePeriods(u.periods_json), 'user', schoolTable),
    /** Terms of Service / Privacy Policy: the current version, and when this user accepted it (null = must accept). */
    terms: { version: POLICY.TERMS_VERSION, accepted_at: u.terms_accepted_at },
  };
}

export async function loadMe(env: Env, u: UserRow) {
  // UA_STANDING=mirror: the role and school admin scope shown are the ones UniAuth's staff roles give (otherwise the row as it is).
  const eff = effectiveAuthority(env, { role: u.role, adminScope: u.admin_scope, schoolId: u.school_id }, u);
  const shown: UserRow = { ...u, role: eff.role, admin_scope: eff.adminScope, school_id: eff.schoolId };
  const school = await readSchoolTable(env, shown.school_id);
  return toMe(shown, school.periods, school.name);
}
