/** Personal settings (S-AUTH-02) and interface language (C-AUTH-05): PATCH /me. */
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { findUserById, loadMe, parseNotifyPrefs, type NotifyPrefs } from './users';

export interface ProfilePatch {
  display_name?: string | undefined;
  default_student_no?: string | null | undefined;
  locale?: 'zh-TW' | 'en' | undefined;
  notify_prefs?: Partial<NotifyPrefs> | undefined;
}

export async function updateProfile(env: Env, userId: string, patch: ProfilePatch) {
  const user = await findUserById(env, userId);
  if (user === null) throw new AppError('common.errUnauthorized');
  const prefs =
    patch.notify_prefs === undefined
      ? null
      : JSON.stringify({ ...parseNotifyPrefs(user.notify_prefs_json), ...stripUndefined(patch.notify_prefs) });
  await env.DB.prepare(
    `UPDATE users SET display_name = COALESCE(?1, display_name),
                      default_student_no = CASE WHEN ?2 THEN ?3 ELSE default_student_no END,
                      locale = COALESCE(?4, locale),
                      notify_prefs_json = COALESCE(?5, notify_prefs_json),
                      updated_at = ?6
      WHERE id = ?7 AND deleted_at IS NULL`,
  )
    .bind(
      patch.display_name ?? null,
      patch.default_student_no !== undefined ? 1 : 0,
      patch.default_student_no ?? null,
      patch.locale ?? null,
      prefs,
      now(),
      userId,
    )
    .run();
  const fresh = await findUserById(env, userId);
  if (fresh === null) throw new AppError('common.errUnauthorized');
  return loadMe(env, fresh);
}

function stripUndefined<T extends object>(o: T): Partial<T> {
  return Object.fromEntries(Object.entries(o).filter(([, v]) => v !== undefined)) as Partial<T>;
}
