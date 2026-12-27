/** Personal settings (S-AUTH-02) and interface language (C-AUTH-05): PATCH /me. */
import { callAuth, READ_RETRIES } from '../../lib/uniauthCall';
import { and, eq, isNull, sql } from 'drizzle-orm';
import { courses, createDb, users, type Database } from '../../db';
import { readTogether } from '../../db/read';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { bumpVersions } from '../../lib/cache';
import { wakeHourlyLater } from '../../lib/jobAlarm';
import { now } from '../../lib/time';
import { isReservedUsername } from '../../lib/username';
import { isUniqueViolation } from '../roster/members';
import { bumpMemberCourseLists, courseNs } from '../courses/courses';
import { setUserSchool } from '../schools/schools';
import { noticeRead } from '../system/notice';
import { pushProfile, uniauthEnabled, unwrapAuth } from './uniauth';
import {
  findUserById,
  loadMe,
  MAX_DISMISSED_HINTS,
  meRead,
  parseDismissedHints,
  parseNotifyPrefs,
  readMe,
  type NotifyPrefs,
  type TimetableVisibility,
  type UserRow,
} from './users';

export interface ProfilePatch {
  display_name?: string | undefined;
  default_student_no?: string | null | undefined;
  locale?: 'zh-TW' | 'en' | undefined;
  school_id?: string | null | undefined;
  notify_prefs?: Partial<NotifyPrefs> | undefined;
  dismiss_hint?: string | undefined;
  /** Already normalized and format-checked by the schema; null clears it. */
  username?: string | null | undefined;
  timetable_visibility?: TimetableVisibility | undefined;
  friend_requests_open?: boolean | undefined;
}

/** GET /me: the account, and the site notice for an App that starts with it. */
export const mePageRead = (db: Database, userId: string) => readTogether({ me: meRead(db, userId), notice: noticeRead(db) });

/** [user]: the account as the sign-in check of this request read it. */
export async function updateProfile(env: Env, user: UserRow, patch: ProfilePatch) {
  const userId = user.id;
  // Keeping one's own (even a now-reserved) name is not a change; a new name must not be reserved.
  if (patch.username != null && patch.username !== user.username && isReservedUsername(patch.username))
    throw new AppError('users.errUsernameReserved');
  // AUTH_BACKEND=uniauth: the language is changed there first and the name only in the account center, or the next
  // sign-in would copy the old ones back. A refused name (409) comes before anything is written.
  // The username is UniAuth's too (its own rules and cooldown): the same account-center answer, the name as it is passes.
  // The first one may still be typed here (UniAuth stores it, then it is mirrored below); changing or clearing it is the
  // account center's.
  if (uniauthEnabled(env) && patch.username !== undefined && patch.username !== user.username) {
    const { status } = unwrapAuth(
      await callAuth(() => env.UNICOU_AUTH.checkSession({ userId: user.id }), { name: 'checkSession', retries: READ_RETRIES }),
    );
    if (status !== 'not_found') {
      if (user.username !== null || patch.username === null) throw new AppError('auth.errManagedByAccountCenter');
      const username = patch.username;
      const first = await callAuth(() => env.UNICOU_AUTH.setInitialUsername({ userId: user.id, username }), {
        name: 'setInitialUsername',
      });
      // It already has one there (set in the account center, not mirrored yet): from now on that is where it is changed.
      if (!first.ok && first.code === 'common.errConflict') throw new AppError('auth.errManagedByAccountCenter');
      patch = { ...patch, username: unwrapAuth(first).username };
    }
  }
  let { display_name: displayName, locale } = patch;
  if (uniauthEnabled(env) && (displayName !== undefined || locale !== undefined)) {
    ({ displayName, locale } = await pushProfile(env, user, { displayName, locale }));
  }
  // May refuse (400 fields.school_id) when the user's own courses would stop fitting the new school's period table.
  if (patch.school_id !== undefined) await setUserSchool(env, userId, patch.school_id, { touch: false });
  const hints =
    patch.dismiss_hint === undefined || parseDismissedHints(user.dismissed_hints_json).includes(patch.dismiss_hint)
      ? null
      : JSON.stringify([...parseDismissedHints(user.dismissed_hints_json), patch.dismiss_hint].slice(-MAX_DISMISSED_HINTS));
  const prefs =
    patch.notify_prefs === undefined
      ? null
      : JSON.stringify({ ...parseNotifyPrefs(user.notify_prefs_json), ...stripUndefined(patch.notify_prefs) });
  try {
    await createDb(env.UNICOU_DB)
      .update(users)
      .set({
        displayName: sql`COALESCE(${displayName ?? null}, ${users.displayName})`,
        // A typed name is the user's own, even when it matches a placeholder: the marker goes (0012).
        ...(displayName !== undefined ? { displayNameKind: null } : {}),
        ...(patch.default_student_no !== undefined ? { defaultStudentNo: patch.default_student_no } : {}),
        ...(patch.username !== undefined ? { username: patch.username } : {}),
        ...(patch.timetable_visibility !== undefined ? { timetableVisibility: patch.timetable_visibility } : {}),
        ...(patch.friend_requests_open !== undefined ? { friendRequestsOpen: patch.friend_requests_open } : {}),
        locale: sql`COALESCE(${locale ?? null}, ${users.locale})`,
        notifyPrefsJson: sql`COALESCE(${prefs}, ${users.notifyPrefsJson})`,
        dismissedHintsJson: sql`COALESCE(${hints}, ${users.dismissedHintsJson})`,
        updatedAt: now(),
      })
      .where(and(eq(users.id, userId), isNull(users.deletedAt)));
  } catch (e) {
    // ux_users_username: another account has it (names are stored lowercase, so this is case-insensitive).
    if (patch.username != null && isUniqueViolation(e, 'users.username')) throw new AppError('users.errUsernameTaken');
    throw e;
  }
  // The study reminder's switch is one of them (jobs/hourly.ts); nothing else in a profile makes work for the hourly jobs.
  if (prefs !== null) wakeHourlyLater(env);
  // Course JSON carries the owner's display name (`owner_name`, cached): refresh the caches of courses they own.
  if (displayName !== undefined && displayName !== user.display_name) await refreshOwnedCourseCaches(env, userId);
  const me = await readMe(env, userId);
  if (me === null) throw new AppError('common.errUnauthorized');
  return me;
}

/**
 * POST /me/become-teacher, kept for older apps (SDD §22.33): a student can no longer switch itself — it must submit a
 * teacher application (409 users.errTeacherApplicationRequired); a teacher gets its account back unchanged (the old
 * no-op); global ta / admin accounts are refused.
 */
export async function becomeTeacher(env: Env, userId: string) {
  const user = await findUserById(env, userId);
  if (user === null) throw new AppError('common.errUnauthorized');
  if (user.role === 'student') throw new AppError('users.errTeacherApplicationRequired');
  if (user.role !== 'teacher') throw new AppError('common.errForbidden');
  return loadMe(env, user);
}

/** Best effort: a failed bump only leaves the old name until the cache TTL. */
async function refreshOwnedCourseCaches(env: Env, userId: string): Promise<void> {
  try {
    const results = await createDb(env.UNICOU_DB)
      .select({ id: courses.id })
      .from(courses)
      .where(and(eq(courses.ownerId, userId), isNull(courses.deletedAt)));
    await bumpVersions(
      env,
      results.map(({ id }) => courseNs(id)),
    );
    await bumpMemberCourseLists(
      env,
      results.map(({ id }) => id),
    );
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'owner_name cache bump failed', user_id: userId, err: String(e) }));
  }
}

function stripUndefined<T extends object>(o: T): Partial<T> {
  return Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined)) as Partial<T>;
}
