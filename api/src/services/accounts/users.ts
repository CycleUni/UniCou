/** User lookups shared by auth middleware and account services. */
import { and, eq, isNull, sql } from 'drizzle-orm';
import { getContext } from 'hono/context-storage';
import { createDb, refreshTokens, users, type Database } from '../../db';
import type { AppEnv, Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uiLocale, type UiLocale } from '../../lib/localeText';
import { parsePeriods, type Period, readSchoolTable, resolvePeriods } from '../periods/periods';
import { effectiveAttendanceDefaults } from './prefs';
import { effectiveTermsVersion } from './termsVersion';
import { teacherApplicationState } from './teacherApplications';

export type GlobalRole = 'student' | 'ta' | 'teacher' | 'admin';

export type AdminScope = 'super' | 'platform' | 'school';

/** Reaches every school (super and platform admins), unlike a school admin. */
export const reachesAllSchools = (scope: AdminScope): boolean => scope !== 'school';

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
  /** The account language preference (users.locale); rides the per-request re-read, no extra query. */
  locale: UiLocale;
  /** Expiry of the Home socket presence hint (users.home_live_until); rides the per-request re-read. */
  homeLiveUntil: number | null;
  /** Whether the current terms version (termsVersion.ts) has been accepted (migration 0001). */
  termsAccepted: boolean;
}

/** When the user accepted the current terms version (epoch ms), NULL if not yet. */
const termsAcceptedAt = sql<
  number | null
>`(SELECT accepted_at FROM user_consents WHERE user_id = ${users.id} AND version = ${effectiveTermsVersion})`;

/** Per-request re-read (SDD §6.6). Soft-deleted users are treated as absent. D1 failure → 503. */
export async function loadAuthUser(env: Env, id: string): Promise<AuthUser | null> {
  return (await readAuthUser(env, id, null))?.user ?? null;
}

/**
 * The per-request re-read plus whether the access token's refresh family has been revoked (sign-out of this device),
 * in ONE query: every authenticated request pays one database round trip, not two.
 * A family is revoked once any of its refresh rows carries revoked_at; a family with no rows at all is not.
 */
export async function loadAuthSession(env: Env, id: string, familyId: string): Promise<{ user: AuthUser; familyRevoked: boolean } | null> {
  const found = await readAuthUser(env, id, familyId);
  return found === null ? null : { user: found.user, familyRevoked: found.familyRevoked };
}

async function readAuthUser(env: Env, id: string, familyId: string | null): Promise<{ user: AuthUser; familyRevoked: boolean } | null> {
  const familyRevoked =
    familyId === null
      ? sql<boolean>`0`.mapWith(Boolean)
      : sql<boolean>`EXISTS (SELECT 1 FROM ${refreshTokens} WHERE ${refreshTokens.familyId} = ${familyId} AND ${refreshTokens.revokedAt} IS NOT NULL)`.mapWith(
          Boolean,
        );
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
        locale: users.locale,
        homeLiveUntil: users.homeLiveUntil,
        termsAcceptedAt,
        familyRevoked,
      })
      .from(users)
      .where(and(eq(users.id, id), isNull(users.deletedAt)))
      .limit(1);
  } catch (e) {
    throw new AppError('common.errUnavailable', { cause: e });
  }
  if (row === undefined) return null;
  const { termsAcceptedAt: at, familyRevoked: revoked, ...rest } = row;
  return { user: { ...rest, termsAccepted: at !== null }, familyRevoked: revoked };
}

/**
 * A user's stored locale: reuses the authenticated request context when the caller already authenticated as
 * that user (saving a redundant DB round trip), falling back to a DB lookup outside request scope or for other users.
 */
export async function localeOf(env: Env, userId: string): Promise<UiLocale> {
  try {
    const auth = getContext<AppEnv>().var.auth;
    if (auth?.userId === userId) return auth.locale;
  } catch {
    // Outside a Hono request context (tests, DOs, crons)
  }
  const [row] = await createDb(env.UNICOU_DB).select({ locale: users.locale }).from(users).where(eq(users.id, userId)).limit(1);
  return uiLocale(row?.locale);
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
  dismissed_hints_json: string | null;
  periods_json: string | null;
  school_id: string | null;
  google_id: string | null;
  attendance_show_on_home: boolean;
  /** Migration 0001_init.sql: the teacher's remembered attendance settings (canonical JSON); NULL = never chose. */
  attendance_defaults_json: string | null;
  /** SDD §22.13 (migration 0001). */
  username: string | null;
  timetable_visibility: TimetableVisibility;
  friend_requests_open: boolean;
  /** The terms version in force, and when this user accepted it (migration 0001); NULL = not yet. */
  terms_version: string;
  terms_accepted_at: number | null;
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
  dismissed_hints_json: users.dismissedHintsJson,
  periods_json: users.periodsJson,
  school_id: users.schoolId,
  // The linked Google identity (user_identities, SDD §22.15); NULL = none.
  google_id: sql<string | null>`(SELECT subject FROM user_identities WHERE user_id = ${users.id} AND provider = 'google')`,
  attendance_show_on_home: users.attendanceShowOnHome,
  attendance_defaults_json: users.attendanceDefaultsJson,
  username: users.username,
  timetable_visibility: users.timetableVisibility,
  friend_requests_open: users.friendRequestsOpen,
  terms_version: effectiveTermsVersion,
  terms_accepted_at: termsAcceptedAt,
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
 * S-AUTH-02 push preferences, one switch per push trigger (D-18: announcements, question opening and the result of
 * the user's own teacher application; attendance never pushes). Missing keys = on; keys no longer listed (the old
 * `attendance_open`) are dropped on read.
 */
export const NOTIFY_PREF_KEYS = [
  'announcement',
  'activity_open',
  'exam_makeup',
  'teacher_application',
  'study_reminder',
  'score_change',
] as const;
/** Off until the user turns it on; every other switch is on unless turned off. */
const OPT_IN: readonly string[] = ['study_reminder'];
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
  return Object.fromEntries(NOTIFY_PREF_KEYS.map((k) => [k, OPT_IN.includes(k) ? stored[k] === true : stored[k] !== false])) as NotifyPrefs;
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
    dismissed_hints: parseDismissedHints(u.dismissed_hints_json),
    /** Default of the attendance "show on students' Home" switch: the user's last choice (migration 0001). */
    attendance_show_on_home: u.attendance_show_on_home,
    /** What a new attendance sheet or schedule starts from: the teacher's last choices, POLICY for the rest (SDD §11.2). */
    attendance_defaults: effectiveAttendanceDefaults(u.attendance_defaults_json),
    school: u.school_id === null ? null : { id: u.school_id, name: schoolName ?? '' },
    periods: resolvePeriods(parsePeriods(u.periods_json), 'user', schoolTable),
    /** Terms of Service / Privacy Policy: the current version, and when this user accepted it (null = must accept). */
    terms: { version: u.terms_version, accepted_at: u.terms_accepted_at },
  };
}

/** GET /me and friends: the profile plus the user's teacher application state (SDD §22.33). */
export async function loadMe(env: Env, u: UserRow) {
  const [school, application] = await Promise.all([readSchoolTable(env, u.school_id), teacherApplicationState(env, u.id, u.role)]);
  return { ...toMe(u, school.periods, school.name), teacher_application: application };
}

/** The closed tips of an account (users.dismissed_hints_json); a damaged value reads as none. */
export const MAX_DISMISSED_HINTS = 50;
export function parseDismissedHints(json: string | null): string[] {
  if (json === null) return [];
  try {
    const v: unknown = JSON.parse(json);
    return Array.isArray(v) ? v.filter((x): x is string => typeof x === 'string').slice(0, MAX_DISMISSED_HINTS) : [];
  } catch {
    return [];
  }
}
