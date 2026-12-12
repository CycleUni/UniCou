/**
 * Sign-in through UniAuth (the CycleUni account), behind AUTH_BACKEND=uniauth (default "local": nothing changes).
 * UniAuth verifies the credential and owns the account's identity; UniCou keeps a mirror row per user (same id) for
 * everything that is UniCou's own — role, school, rosters, bans — and starts its own session family as before.
 *   - Mirror: found by UniAuth id; else created (student, activated, no password). A local row with the same e-mail
 *     but another id (a pending roster / TA invitation made before UniAuth knew the person) cannot be re-keyed, so
 *     that sign-in is refused (common.errConflict) until invitations are created through UniAuth's createInvite.
 *   - Bans stay here (is_banned / is_active on the mirror); UniAuth's own lock arrives as errAccountDisabled.
 */
import { and, eq, isNull } from 'drizzle-orm';
import { createDb, userConsents, users } from '../../db';
import type { Env } from '../../env';
import { AppError, ERROR_CODES, type ErrorCode } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import type { UniAuthResult, UniAuthStanding, UniAuthUser } from '../../lib/uniauth';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { isUniqueViolation } from '../roster/members';
import { mergeData } from './linking';
import { applyStanding } from './standing';
import { revokeAllForUser } from './sessions';
import { findUserByEmail, findUserById, normaliseEmail, type UserRow } from './users';

export const uniauthEnabled = (env: Env): boolean => env.AUTH_BACKEND === 'uniauth';

/** The data of a successful RPC, or the AppError for its error code (unknown codes: 503 unavailable). */
// UniAuth codes UniCou words differently (or answers with a plain validation error). The keys are UniAuth's codes, not UniCou's:
// the error-codes check skips them (scripts/error-code-scan.ts); the values are typed, so they must be registered.
// error-codes:foreign-begin
const RENAMED: Record<string, ErrorCode> = {
  'auth.errIdTokenInvalid': 'auth.errGoogleTokenInvalid',
  'auth.errEmailUnverified': 'auth.errGoogleEmailUnverified',
  'auth.errInvalidCode': 'auth.errInvalidCredentials',
  'auth.errTokenInvalid': 'common.errValidation',
  'auth.errPasswordNotSet': 'common.errValidation',
  'auth.errProviderNotConfigured': 'common.errUnavailable',
  'users.errEmailTaken': 'common.errConflict',
  'users.errUsernameCooldown': 'common.errConflict',
  'auth.errPasskeyFailed': 'auth.errInvalidCredentials',
  'auth.errInvalidRedirect': 'common.errValidation',
};
// error-codes:foreign-end

export function unwrapAuth<T>(r: UniAuthResult<T>): T {
  if (r.ok) return r.data;
  const code = r.code in ERROR_CODES ? (r.code as ErrorCode) : (RENAMED[r.code] ?? 'common.errUnavailable');
  // UniAuth names the rebind offer in camelCase; UniCou's clients know snake_case.
  const { rebindToken, reasonCode, publicNote, expiresAt, appealUrl, ...rest } = r.extra ?? {};
  const extra: Record<string, unknown> = rebindToken === undefined ? rest : { ...rest, rebind_token: rebindToken };
  // The restriction details (auth.errAccountRestricted) in the snake_case the app and the console read.
  if (reasonCode !== undefined) {
    Object.assign(extra, {
      reason_code: reasonCode,
      public_note: publicNote ?? null,
      expires_at: expiresAt ?? null,
      appeal_url: appealUrl ?? null,
    });
  }
  throw new AppError(code, Object.keys(extra).length === 0 ? {} : { extra });
}

/** UniCou's languages are zh-TW and en: UniAuth's zh-HK is kept as zh-TW here. */
export const unicouLocale = (l: UniAuthUser['locale']): 'zh-TW' | 'en' => (l === 'en' ? 'en' : 'zh-TW');

/**
 * The local row for a UniAuth user, created on first sight and refreshed (name, address, locale, username) after. The sign-in
 * result's [standing] goes into the standing mirror before the row is read back, so the session that follows is made with the
 * token counter the mirror ended up with and the first request needs no UniAuth call.
 */
export async function mirrorUser(env: Env, au: UniAuthUser, standing?: UniAuthStanding): Promise<UserRow> {
  const row = await mirrorRow(env, au);
  if (standing === undefined || standing.userId !== au.id) return row;
  const res = await applyStanding(env, standing, 'rpc');
  // UniAuth ended its sessions (password change, sign out everywhere): so do ours, before this sign-in's session is made.
  if (res.tokenRaised) {
    const db = createDb(env.UNICOU_DB);
    await db.batch(revokeAllForUser(db, au.id));
  }
  return (await findUserById(env, au.id)) ?? row;
}

async function mirrorRow(env: Env, au: UniAuthUser): Promise<UserRow> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const email = normaliseEmail(au.email);
  const locale = unicouLocale(au.locale);
  const existing = await findUserById(env, au.id);
  if (existing !== null) {
    if (existing.activated_at === null) {
      // The invited row (made with UniAuth's id): signing in claims it.
      await db
        .update(users)
        .set({ activatedAt: t, inviteExpiresAt: null, emailVerifiedAt: au.emailVerified ? t : null, updatedAt: t })
        .where(eq(users.id, au.id));
    }
    if (existing.email !== email || existing.display_name !== au.displayName || existing.locale !== locale) {
      try {
        await db.update(users).set({ email, displayName: au.displayName, locale, updatedAt: t }).where(eq(users.id, au.id));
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
      locale,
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

/**
 * The id for a pending (invited) account of [email]: with UniAuth on, the id UniAuth gives (it creates the pending
 * account there, or answers the existing person's id), so the invitee's later sign-in finds this row; else a new id.
 * A person UniAuth already knows as active is added to [activated]: after inserting the row, call activateInvited so the
 * cleanup job never treats a real account as an unclaimed invitation.
 */
export async function inviteId(env: Env, email: string, displayName?: string, activated?: Set<string>): Promise<string> {
  if (!uniauthEnabled(env)) return uuidv7();
  const r = unwrapAuth(await env.UNICOU_AUTH.createInvite({ email, ...(displayName === undefined ? {} : { displayName }) }));
  if (r.activated) activated?.add(r.userId);
  return r.userId;
}

/** Mark rows made for people UniAuth already knows as active: activated now, no invitation expiry. */
export async function activateInvited(env: Env, ids: ReadonlySet<string>): Promise<void> {
  if (ids.size === 0) return;
  const t = now();
  const db = createDb(env.UNICOU_DB);
  for (const id of ids) {
    await db
      .update(users)
      .set({ activatedAt: t, inviteExpiresAt: null, emailVerifiedAt: t, updatedAt: t })
      .where(and(eq(users.id, id), isNull(users.activatedAt)));
  }
}

/**
 * UniAuth's `account.merged`: move [from]'s UniCou data into [to] with the same rules as the in-app merge, then tell
 * UniAuth. If UniCou only knows [from], [to] gets a row first (its address is fixed at its next sign-in). A refusal
 * (shared course, live activity) is answered as a failed merge with the reason code, so UniAuth keeps both accounts.
 */
export async function mergeFromEvent(env: Env, e: { requestId: string; fromUserId: string; toUserId: string }): Promise<void> {
  const src = await findUserById(env, e.fromUserId);
  if (src !== null) {
    try {
      if ((await findUserById(env, e.toUserId)) === null) {
        const t = now();
        await createDb(env.UNICOU_DB)
          .insert(users)
          .values({
            id: e.toUserId,
            email: `merged-target+${e.toUserId}@invalid.unicou`,
            displayName: src.display_name,
            role: src.role,
            schoolId: src.school_id,
            locale: src.locale,
            activatedAt: t,
            emailVerifiedAt: t,
            createdAt: t,
            updatedAt: t,
          })
          .onConflictDoNothing();
      }
      await mergeData(env, e.toUserId, e.fromUserId, {}, { checkProviders: false });
    } catch (err) {
      if (!(err instanceof AppError)) throw err;
      unwrapAuth(await env.UNICOU_AUTH.ackMerge({ requestId: e.requestId, ok: false, reason: err.code }));
      return;
    }
  }
  unwrapAuth(await env.UNICOU_AUTH.ackMerge({ requestId: e.requestId, ok: true }));
}

/**
 * UniAuth already holds this person's acceptance of the current terms (nothing left in consentsRequired): record it
 * locally for POLICY.TERMS_VERSION so UniCou does not ask a second time. Otherwise UniCou's own prompt runs, and
 * acceptTerms passes the acceptance on to UniAuth.
 */
export async function syncConsent(env: Env, userId: string, consentsRequired: readonly string[] | undefined): Promise<void> {
  if (consentsRequired === undefined || consentsRequired.length > 0) return;
  await createDb(env.UNICOU_DB)
    .insert(userConsents)
    .values({ userId, version: POLICY.TERMS_VERSION, acceptedAt: now() })
    .onConflictDoNothing();
}

/** The person accepted UniCou's terms screen: record the current UniAuth versions of the documents it covers. */
export async function acceptInUniauth(env: Env, userId: string): Promise<void> {
  const { documents } = unwrapAuth(await env.UNICOU_AUTH.getTerms());
  const { standing } = unwrapAuth(await env.UNICOU_AUTH.acceptConsents({ userId, documents }));
  // Write-through: the answer carries the new standing, so the next request is not held back until an event arrives.
  if (standing !== undefined) await applyStanding(env, standing, 'rpc');
}
