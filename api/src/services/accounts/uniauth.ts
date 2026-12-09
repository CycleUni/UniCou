/**
 * Sign-in through UniAuth (the CycleUni account), behind AUTH_BACKEND=uniauth (default "local": nothing changes).
 * UniAuth verifies the credential and owns the account's identity; UniCou keeps a mirror row per user (same id) for
 * everything that is UniCou's own — role, school, rosters, bans — and starts its own session family as before.
 *   - Mirror: found by UniAuth id; else created (student, activated, no password). A local row with the same e-mail
 *     but another id (a pending roster / TA invitation made before UniAuth knew the person) cannot be re-keyed, so
 *     that sign-in is refused (common.errConflict) until invitations are created through UniAuth's createInvite.
 *   - Bans stay here (is_banned / is_active on the mirror); UniAuth's own lock arrives as errAccountDisabled.
 */
import { eq } from 'drizzle-orm';
import { createDb, users } from '../../db';
import type { Env } from '../../env';
import { AppError, ERROR_CODES, type ErrorCode } from '../../lib/errors';
import type { UniAuthResult, UniAuthUser } from '../../lib/uniauth';
import { now } from '../../lib/time';
import { isUniqueViolation } from '../roster/members';
import { findUserByEmail, findUserById, normaliseEmail, type UserRow } from './users';

export const uniauthEnabled = (env: Env): boolean => env.AUTH_BACKEND === 'uniauth';

/** The data of a successful RPC, or the AppError for its error code (unknown codes: 503 unavailable). */
export function unwrapAuth<T>(r: UniAuthResult<T>): T {
  if (r.ok) return r.data;
  const code = r.code in ERROR_CODES ? (r.code as ErrorCode) : 'common.errUnavailable';
  throw new AppError(code, r.extra === undefined ? {} : { extra: r.extra });
}

/** The local row for a UniAuth user, created on first sight and refreshed (name, address, locale, username) after. */
export async function mirrorUser(env: Env, au: UniAuthUser): Promise<UserRow> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const email = normaliseEmail(au.email);
  const existing = await findUserById(env, au.id);
  if (existing !== null) {
    if (existing.email !== email || existing.display_name !== au.displayName || existing.locale !== au.locale) {
      try {
        await db.update(users).set({ email, displayName: au.displayName, locale: au.locale, updatedAt: t }).where(eq(users.id, au.id));
      } catch (e) {
        if (!isUniqueViolation(e)) throw e;
        throw new AppError('common.errConflict');
      }
    }
    return (await findUserById(env, au.id)) ?? existing;
  }
  if ((await findUserByEmail(env, email)) !== null) throw new AppError('common.errConflict');
  try {
    await db.insert(users).values({
      id: au.id,
      email,
      passwordHash: null,
      passwordParams: null,
      displayName: au.displayName,
      locale: au.locale,
      role: 'student',
      emailVerifiedAt: au.emailVerified ? t : null,
      activatedAt: t,
      createdAt: t,
      updatedAt: t,
    });
  } catch (e) {
    if (!isUniqueViolation(e)) throw e; // a concurrent first sign-in created it
  }
  const row = await findUserById(env, au.id);
  if (row === null) throw new AppError('common.errConflict');
  return row;
}
