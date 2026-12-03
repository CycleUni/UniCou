/** Personal settings (S-AUTH-02) and interface language (C-AUTH-05): PATCH /me. */
import { and, eq, isNull, sql } from 'drizzle-orm';
import { courses, createDb, users } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { bumpVersion } from '../../lib/cache';
import { now } from '../../lib/time';
import { isReservedUsername } from '../../lib/username';
import { isUniqueViolation } from '../roster/members';
import { bumpMemberCourseLists, courseNs } from '../courses/courses';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { setUserSchool } from '../schools/schools';
import { findUserById, loadMe, parseNotifyPrefs, type NotifyPrefs, type TimetableVisibility } from './users';

export interface ProfilePatch {
  display_name?: string | undefined;
  default_student_no?: string | null | undefined;
  locale?: 'zh-TW' | 'en' | undefined;
  school_id?: string | null | undefined;
  notify_prefs?: Partial<NotifyPrefs> | undefined;
  /** Already normalised and format-checked by the schema; null clears it. */
  username?: string | null | undefined;
  timetable_visibility?: TimetableVisibility | undefined;
  friend_requests_open?: boolean | undefined;
}

export async function updateProfile(env: Env, userId: string, patch: ProfilePatch) {
  const user = await findUserById(env, userId);
  if (user === null) throw new AppError('common.errUnauthorized');
  // Keeping one's own (even a now-reserved) name is not a change; a new name must not be reserved.
  if (patch.username != null && patch.username !== user.username && isReservedUsername(patch.username))
    throw new AppError('users.errUsernameReserved');
  // May refuse (400 fields.school_id) when the user's own courses would stop fitting the new school's period table.
  if (patch.school_id !== undefined) await setUserSchool(env, userId, patch.school_id, { touch: false });
  const prefs =
    patch.notify_prefs === undefined
      ? null
      : JSON.stringify({ ...parseNotifyPrefs(user.notify_prefs_json), ...stripUndefined(patch.notify_prefs) });
  try {
    await createDb(env.UNICOU_DB)
      .update(users)
      .set({
        displayName: sql`COALESCE(${patch.display_name ?? null}, ${users.displayName})`,
        ...(patch.default_student_no !== undefined ? { defaultStudentNo: patch.default_student_no } : {}),
        ...(patch.username !== undefined ? { username: patch.username } : {}),
        ...(patch.timetable_visibility !== undefined ? { timetableVisibility: patch.timetable_visibility } : {}),
        ...(patch.friend_requests_open !== undefined ? { friendRequestsOpen: patch.friend_requests_open } : {}),
        locale: sql`COALESCE(${patch.locale ?? null}, ${users.locale})`,
        notifyPrefsJson: sql`COALESCE(${prefs}, ${users.notifyPrefsJson})`,
        updatedAt: now(),
      })
      .where(and(eq(users.id, userId), isNull(users.deletedAt)));
  } catch (e) {
    // ux_users_username: another account has it (names are stored lowercase, so this is case-insensitive).
    if (patch.username != null && isUniqueViolation(e, 'users.username')) throw new AppError('users.errUsernameTaken');
    throw e;
  }
  // Course JSON carries the owner's display name (`owner_name`, cached): refresh the caches of courses they own.
  if (patch.display_name !== undefined && patch.display_name !== user.display_name) await refreshOwnedCourseCaches(env, userId);
  const fresh = await findUserById(env, userId);
  if (fresh === null) throw new AppError('common.errUnauthorized');
  return loadMe(env, fresh);
}

/**
 * Settings → "switch to teacher": a student account becomes a teacher account (no admin approval).
 * Idempotent for teachers; global ta / admin accounts are refused. Role is re-read from D1 on every request,
 * so existing sessions pick it up without a new token.
 */
export async function becomeTeacher(env: Env, userId: string, meta: RequestMeta) {
  const user = await findUserById(env, userId);
  if (user === null) throw new AppError('common.errUnauthorized');
  if (user.role !== 'teacher') {
    if (user.role !== 'student') throw new AppError('common.errForbidden');
    const t = now();
    const db = createDb(env.UNICOU_DB);
    await db.batch([
      db
        .update(users)
        .set({ role: 'teacher', updatedAt: t })
        .where(and(eq(users.id, userId), eq(users.role, 'student'), isNull(users.deletedAt))),
      auditInsert(db, { actorId: userId, action: 'user.become_teacher', targetType: 'user', targetId: userId, ...meta }),
    ]);
  }
  const fresh = await findUserById(env, userId);
  if (fresh === null) throw new AppError('common.errUnauthorized');
  return loadMe(env, fresh);
}

/** Best effort: a failed bump only leaves the old name until the cache TTL. */
async function refreshOwnedCourseCaches(env: Env, userId: string): Promise<void> {
  try {
    const results = await createDb(env.UNICOU_DB)
      .select({ id: courses.id })
      .from(courses)
      .where(and(eq(courses.ownerId, userId), isNull(courses.deletedAt)));
    for (const { id } of results) await Promise.all([bumpVersion(env, courseNs(id)), bumpMemberCourseLists(env, id)]);
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'owner_name cache bump failed', user_id: userId, err: String(e) }));
  }
}

function stripUndefined<T extends object>(o: T): Partial<T> {
  return Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined)) as Partial<T>;
}
