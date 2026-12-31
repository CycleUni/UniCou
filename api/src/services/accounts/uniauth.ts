/**
 * Sign-in through UniAuth (the CycleUni account), behind AUTH_BACKEND=uniauth (default "local": nothing changes).
 * UniAuth verifies the credential and owns the account's identity; UniCou keeps a mirror row per user (same id) for
 * everything that is UniCou's own — role, school, rosters, bans — and starts its own session family as before.
 *   - Mirror: found by UniAuth id; else created (student, activated, no password). A local row with the same e-mail
 *     but another id (a pending roster / TA invitation made before UniAuth knew the person) cannot be re-keyed, so
 *     that sign-in is refused (common.errConflict) until invitations are created through UniAuth's createInvite.
 *   - An account whose e-mail was never confirmed is refused (auth.errEmailNotVerified): UniAuth lets it sign in, but
 *     anyone can register somebody else's address, and the mirror would give them that person's courses.
 *   - Name, picture, e-mail and language are UniAuth's: they are copied here on sign-in and refresh, and edits go there first.
 *   - Bans stay here (is_banned / is_active on the mirror); UniAuth's own lock arrives as errAccountDisabled.
 */
import { callAuth, READ_RETRIES } from '../../lib/uniauthCall';
import { and, eq, isNull, or } from 'drizzle-orm';
import { createDb, mergeRefusals, userConsents, users } from '../../db';
import type { Env } from '../../env';
import { AppError, ERROR_CODES, type ErrorCode } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { inList } from '../../lib/sql';
import { localeHere, type UniAuthResult, type UniAuthRpc, type UniAuthUser } from '../../lib/uniauth';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { currentTermsVersion } from './termsVersion';
import { ask } from './uniauthSession';
import { isUniqueViolation } from '../roster/members';
import { mergeData, mergeTargetEmail } from './linking';
import { findUserById, findUserByIdOrEmail, normaliseEmail, type AvatarVisibility, type Me, type UserRow } from './users';

export const uniauthEnabled = (env: Env): boolean => env.AUTH_BACKEND === 'uniauth';

/** UniCou's own e-mail / password sign-in: local development and the automated tests. Production never has it, whatever AUTH_BACKEND says. */
export const passwordSignInEnabled = (env: Env): boolean => !uniauthEnabled(env) && env.ENVIRONMENT !== 'production';

/** UniAuth codes UniCou has its own name for. */
const ALIASES: Record<string, ErrorCode> = {
  'auth.errIdTokenInvalid': 'auth.errInvalidCredentials',
  'auth.errInvalidCode': 'auth.errSignInCodeInvalid',
  // A sanction in force at UniAuth (extra: kind, reasonCode, publicNote, expiresAt, appealUrl).
  'auth.errAccountRestricted': 'auth.errAccountDisabled',
  // A Google / Apple token whose address the provider has not confirmed.
  'auth.errEmailUnverified': 'auth.errEmailNotVerified',
  // CycleUni staff with Google, Apple or a school linked: a password alone is refused there.
  'auth.errStaffPasswordSignIn': 'auth.errSecondFactorRequired',
  // ... and they keep one way in that is not a password.
  'auth.errStaffPasskeyRequired': 'auth.errPasskeyLast',
};

/** The data of a successful RPC, or the AppError for its error code (unknown codes: 503 unavailable). */
export function unwrapAuth<T>(r: UniAuthResult<T>): T {
  if (r.ok) return r.data;
  const code = ALIASES[r.code] ?? (r.code in ERROR_CODES ? (r.code as ErrorCode) : 'common.errUnavailable');
  // UniAuth names the rebind offer in camelCase; UniCou's clients know snake_case.
  const { rebindToken, ...rest } = r.extra ?? {};
  const extra = rebindToken === undefined ? rest : { ...rest, rebind_token: rebindToken };
  throw new AppError(code, Object.keys(extra).length === 0 ? {} : { extra });
}

export function assertEmailVerified(au: UniAuthUser): void {
  if (!au.emailVerified) throw new AppError('auth.errEmailNotVerified');
}

/** The picture and who may see it. An older UniAuth sends only one that is for everyone; a value not known here is for nobody else. */
function avatarOf(au: UniAuthUser): { avatarUrl: string | null; avatarVisibility: AvatarVisibility } {
  if (au.avatarVisibility === undefined) return { avatarUrl: au.avatarUrl, avatarVisibility: au.avatarUrl === null ? 'self' : 'everyone' };
  const known = users.avatarVisibility.enumValues.includes(au.avatarVisibility);
  return { avatarUrl: au.picture ?? null, avatarVisibility: known ? au.avatarVisibility : 'self' };
}

/** True when it wrote (the name, picture, address, language or username changed). */
export async function refreshMirror(env: Env, existing: UserRow, au: UniAuthUser): Promise<boolean> {
  const email = normaliseEmail(au.email);
  const locale = localeHere(au.locale);
  const username = au.username ?? null;
  const avatar = avatarOf(au);
  const baseSame =
    existing.email === email &&
    existing.display_name === au.displayName &&
    existing.locale === locale &&
    existing.avatar_url === avatar.avatarUrl &&
    existing.avatar_visibility === avatar.avatarVisibility;
  const nameSame = existing.username === username;
  if (baseSame && nameSame) return false;
  const db = createDb(env.UNICOU_DB);
  try {
    if (!baseSame)
      await db
        .update(users)
        .set({ email, displayName: au.displayName, locale, ...avatar, updatedAt: now() })
        .where(eq(users.id, au.id));
  } catch (e) {
    if (!isUniqueViolation(e)) throw e;
    throw new AppError('common.errConflict');
  }
  if (!nameSame) {
    // UniAuth owns the username (its own rules and cooldown). A local row that still holds the same name for another
    // account (from before the two were joined) must not block the sign-in: the old name stays until it is freed.
    try {
      await db.update(users).set({ username, updatedAt: now() }).where(eq(users.id, au.id));
    } catch (e) {
      if (!isUniqueViolation(e)) throw e;
      console.warn(JSON.stringify({ level: 'warn', msg: 'username mirror conflict', user_id: au.id }));
    }
  }
  return true;
}

/**
 * Pull what the account center holds now (name, picture, address, language, username) into this account, without waiting for the
 * next sign-in or token rotation. Best effort: UniAuth being slow or unreachable, or an account it does not have, leaves
 * the local copy as it was. Does nothing without AUTH_BACKEND=uniauth. True when [existing] may be out of date now.
 */
export async function syncFromAccountCenter(env: Env, existing: UserRow): Promise<boolean> {
  if (!uniauthEnabled(env)) return false;
  const check = await ask(env, existing.id);
  if (check === 'unreachable' || check === 'refused' || check.status !== 'ok' || check.user === undefined) return false;
  try {
    return await refreshMirror(env, existing, check.user);
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'uniauth.sync_failed', err: e instanceof Error ? e.message : String(e) }));
    return true;
  }
}

/**
 * UniAuth said this person's profile changed (`profile.changed`): the same pull, but it has to happen, since a picture that is no longer
 * for everyone is shown to others until it does. Throws when UniAuth gives no answer, so that the queue tries again.
 */
export async function syncProfileOnEvent(env: Env, userId: string): Promise<void> {
  if (!uniauthEnabled(env)) return;
  const existing = await findUserById(env, userId);
  if (existing === null) return;
  const check = await ask(env, userId);
  if (check === 'unreachable' || check === 'refused') throw new Error(`uniauth ${check}`);
  if (check.status === 'ok' && check.user !== undefined) await refreshMirror(env, existing, check.user);
}

/**
 * The local row for a UniAuth user, created on first sight ([created]) and refreshed (name, picture, address, locale) after.
 * [profile] makes the public profile from the row, as long as its school and its role stay; null for a row just created.
 */
export async function mirrorUser(
  env: Env,
  au: UniAuthUser,
): Promise<{ user: UserRow; created: boolean; profile: ((u: UserRow) => Me) | null }> {
  assertEmailVerified(au); // before anything is written: this also claims invitations
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const email = normaliseEmail(au.email);
  const { byId: existing, byEmail, profile } = await findUserByIdOrEmail(env, au.id, email);
  if (existing !== null) {
    const claimed = existing.activated_at === null;
    if (claimed) {
      // The invited row (made with UniAuth's id): signing in claims it.
      await db.update(users).set({ activatedAt: t, inviteExpiresAt: null, emailVerifiedAt: t, updatedAt: t }).where(eq(users.id, au.id));
    }
    const changed = await refreshMirror(env, existing, au);
    return { user: changed || claimed ? ((await findUserById(env, au.id)) ?? existing) : existing, created: false, profile };
  }
  if (byEmail !== null) throw new AppError('common.errConflict');
  try {
    await db.insert(users).values({
      id: au.id,
      email,
      passwordHash: null,
      passwordParams: null,
      displayName: au.displayName,
      username: au.username ?? null,
      ...avatarOf(au),
      locale: localeHere(au.locale),
      role: 'student',
      emailVerifiedAt: t,
      activatedAt: t,
      createdAt: t,
      updatedAt: t,
    });
  } catch (e) {
    if (!isUniqueViolation(e)) throw e; // a concurrent first sign-in created it
  }
  const row = await findUserById(env, au.id);
  if (row === null) throw new AppError('common.errConflict');
  return { user: row, created: true, profile: null };
}

/**
 * The id for a pending (invited) account of [email]: with UniAuth on, the id UniAuth gives (it creates the pending
 * account there, or answers the existing person's id), so the invitee's later sign-in finds this row; else a new id.
 * A person UniAuth already knows as active is added to [activated]: after inserting the row, call activateInvited so the
 * cleanup job never treats a real account as an unclaimed invitation.
 */
export async function inviteId(env: Env, email: string, displayName?: string, activated?: Set<string>): Promise<string> {
  if (!uniauthEnabled(env)) return uuidv7();
  const r = unwrapAuth(
    await callAuth(
      () =>
        env.UNICOU_AUTH.createInvite({
          email,
          ...(displayName === undefined ? {} : { displayName }),
          expiresAt: now() + POLICY.INVITE_TTL,
        }),
      { name: 'createInvite' },
    ),
  );
  if (r.activated) activated?.add(r.userId);
  return r.userId;
}

/** createInvites takes this many at most. */
const INVITE_CHUNK = 200;
/** Without it: this many createInvite calls at a time. */
const INVITES_AT_ONCE = 10;

/**
 * `inviteId` for many people, in their order. One refused or failed call fails them all, as with one call each: what UniAuth
 * made by then is a pending account, which the next try gets back.
 */
export async function inviteIdsFor(
  env: Env,
  people: readonly { email: string; displayName: string }[],
  activated: Set<string>,
): Promise<string[]> {
  if (!uniauthEnabled(env)) return people.map(() => uuidv7());
  const ids: string[] = [];
  for (let k = 0; k < people.length; k += INVITE_CHUNK) {
    const invites = people.slice(k, k + INVITE_CHUNK);
    const r = await callAuth(() => createInvites(env, { invites, expiresAt: now() + POLICY.INVITE_TTL }), {
      name: 'createInvites',
      // Up to 200 accounts in one call, where the usual limit was for one.
      timeoutMs: 4 * POLICY.UNIAUTH_TIMEOUT,
    });
    // This UniAuth has no batch: the first chunk finds out.
    if (r === null) break;
    const found = unwrapAuth(r);
    if (found.length !== invites.length) throw new AppError('common.errUnavailable', { extra: { reason: 'uniauth_invites' } });
    for (const one of found) {
      if (one.activated) activated.add(one.userId);
      ids.push(one.userId);
    }
  }
  for (let k = ids.length; k < people.length; k += INVITES_AT_ONCE) {
    const some = people.slice(k, k + INVITES_AT_ONCE);
    ids.push(...(await Promise.all(some.map((p) => inviteId(env, p.email, p.displayName, activated)))));
  }
  return ids;
}

/**
 * Null when the bound UniAuth is older than the method (the two Workers deploy at different times). Caught inside callAuth's call,
 * so it is an answer there, not a failure that counts towards the breaker. Only this method's own message: a TypeError out of
 * UniAuth's code also arrives as a TypeError.
 */
async function createInvites(env: Env, input: Parameters<UniAuthRpc['createInvites']>[0]) {
  try {
    return await env.UNICOU_AUTH.createInvites(input);
  } catch (e) {
    if (e instanceof TypeError && e.message.includes('does not implement the method "createInvites"')) return null;
    throw e;
  }
}

/** Mark rows made for people UniAuth already knows as active: activated now, no invitation expiry. */
export async function activateInvited(env: Env, ids: ReadonlySet<string>): Promise<void> {
  if (ids.size === 0) return;
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const all = [...ids];
  for (let i = 0; i < all.length; i += 500) {
    const chunk = all.slice(i, i + 500);
    await db
      .update(users)
      .set({ activatedAt: t, inviteExpiresAt: null, emailVerifiedAt: t, updatedAt: t })
      .where(and(inList(users.id, chunk), isNull(users.activatedAt)));
  }
}

/**
 * UniAuth's `account.merged`: move [from]'s UniCou data into [to] with the same rules as the in-app merge, then tell
 * UniAuth. If UniCou only knows [from], [to] gets a row first (its address is fixed at its next sign-in): a plain student,
 * because the row stays when the merge is refused; the merge itself carries the role over. A refusal (a banned account, staff in
 * one account and student in the other, live activity) is answered as a failed merge with the reason code, so UniAuth keeps both accounts.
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
            email: mergeTargetEmail(e.toUserId),
            displayName: src.display_name,
            role: 'student',
            schoolId: src.school_id,
            locale: src.locale,
            activatedAt: t,
            emailVerifiedAt: t,
            createdAt: t,
            updatedAt: t,
          })
          .onConflictDoNothing();
      }
      await mergeData(env, e.toUserId, e.fromUserId, {});
      await createDb(env.UNICOU_DB)
        .delete(mergeRefusals)
        .where(or(eq(mergeRefusals.fromUserId, e.fromUserId), eq(mergeRefusals.toUserId, e.fromUserId)));
    } catch (err) {
      if (!(err instanceof AppError)) throw err;
      // Kept for course staff (the roster shows why). Written before the ack, which may fail and redeliver.
      await createDb(env.UNICOU_DB)
        .insert(mergeRefusals)
        .values({ requestId: e.requestId, fromUserId: e.fromUserId, toUserId: e.toUserId, reason: err.code, createdAt: now() })
        .onConflictDoNothing();
      unwrapAuth(
        await callAuth(() => env.UNICOU_AUTH.ackMerge({ requestId: e.requestId, ok: false, reason: err.code }), { name: 'ackMerge' }),
      );
      return;
    }
  }
  unwrapAuth(await callAuth(() => env.UNICOU_AUTH.ackMerge({ requestId: e.requestId, ok: true }), { name: 'ackMerge' }));
}

/**
 * Make the local acceptance agree with UniAuth after a sign-in. Nothing left to accept there: record it here, so UniCou
 * does not ask a second time. Something left: forget the local one, so UniCou's prompt runs and acceptTerms passes the
 * acceptance on to UniAuth. No answer, or [user] (just read) agrees already: leave things as they are. True when it wrote.
 */
export async function syncConsent(env: Env, user: UserRow, consentsRequired: readonly string[] | undefined): Promise<boolean> {
  if (consentsRequired === undefined) return false;
  const accepted = consentsRequired.length === 0;
  if (accepted === (user.terms_accepted_at !== null)) return false;
  const db = createDb(env.UNICOU_DB);
  const version = user.terms_version;
  if (accepted) await db.insert(userConsents).values({ userId: user.id, version, acceptedAt: now() }).onConflictDoNothing();
  else await db.delete(userConsents).where(and(eq(userConsents.userId, user.id), eq(userConsents.version, version)));
  return true;
}

/** UniAuth no longer holds an acceptance of the current documents: the person is asked again. */
export async function forgetConsent(env: Env, userId: string): Promise<void> {
  await createDb(env.UNICOU_DB)
    .delete(userConsents)
    .where(and(eq(userConsents.userId, userId), eq(userConsents.version, await currentTermsVersion(env))));
}

/** The person accepted UniCou's terms screen: record the current UniAuth versions of the documents it covers. */
export async function acceptInUniauth(env: Env, userId: string): Promise<void> {
  const { documents } = unwrapAuth(await callAuth(() => env.UNICOU_AUTH.getTerms(), { name: 'getTerms', retries: READ_RETRIES }));
  unwrapAuth(await callAuth(() => env.UNICOU_AUTH.acceptConsents({ userId, documents }), { name: 'acceptConsents' }));
}

/**
 * PATCH /me name and language with UniAuth accounts. The language is set there first (setLocale) and stored as it
 * answers. A new name belongs to the account center (409 auth.errManagedByAccountCenter); the name as it is passes, so a
 * form that sends every field still saves the rest. An account UniAuth does not have (a UniCou school sign-in from
 * before the switch) keeps both edits here.
 */
export async function pushProfile(
  env: Env,
  user: { id: string; display_name: string },
  patch: { displayName?: string | undefined; locale?: 'zh-TW' | 'en' | undefined },
): Promise<{ displayName?: string | undefined; locale?: 'zh-TW' | 'en' | undefined }> {
  const out = { ...patch };
  if (patch.displayName !== undefined && patch.displayName !== user.display_name) {
    const { status } = unwrapAuth(
      await callAuth(() => env.UNICOU_AUTH.checkSession({ userId: user.id }), { name: 'checkSession', retries: READ_RETRIES }),
    );
    if (status !== 'not_found') throw new AppError('auth.errManagedByAccountCenter');
  }
  if (patch.locale !== undefined) {
    const locale = patch.locale;
    const r = await callAuth(() => env.UNICOU_AUTH.setLocale({ userId: user.id, locale }), { name: 'setLocale' });
    // An account UniAuth does not have keeps the language here only.
    if (!r.ok && r.code === 'common.errNotFound') return out;
    out.locale = localeHere(unwrapAuth(r).locale);
  }
  return out;
}

/** GET /me/identities: how this person can confirm themselves, as UniAuth knows it (the mirror row has none). */
export async function uniauthSignInMethods(env: Env, userId: string) {
  const r = await callAuth(() => env.UNICOU_AUTH.getAuthState({ userId }), { name: 'getAuthState', retries: READ_RETRIES });
  if (!r.ok && r.code === 'common.errNotFound') return { identities: [], has_password: false };
  const { user, identities } = unwrapAuth(r);
  // No CycleUni password, but a school account whose password UniAuth can check: the same field asks for that one.
  const school = user.hasPassword ? undefined : identities.find((i) => i.provider === 'sso' && i.schoolPassword === true);
  return {
    identities: identities.map((i) => ({ provider: i.provider, email: i.email, created_at: i.createdAt })),
    has_password: user.hasPassword,
    ...(school === undefined ? {} : { school_password: { email: school.email } }),
  };
}
