/**
 * Account flows (SDD §6, §9.2 AUTH): login, Google / Apple sign-in, re-authentication.
 * E-mail is not sent for now, so there is no self-registration, e-mail verification, activation link or password
 * reset: accounts come from Google / Apple sign-in, which also claims a pending roster / TA invitation.
 * Anti-enumeration (SDD §7 #8): unknown, unactivated (pending invitation) and wrong-password logins look identical.
 */
import { and, eq, isNull, sql } from 'drizzle-orm';
import { createDb, userIdentities, users } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { outcomeGuard } from '../../middleware/rateLimit';
import { audit, auditInsert, type RequestMeta } from '../admin/audit';
import { isUniqueViolation } from '../roster/members';
import { appleAudiences, appleEmailVerified, verifyAppleIdToken, type AppleClaims } from './apple';
import { googleEmailVerified, GoogleTokenInvalid, GoogleUnavailable, verifyGoogleIdToken, type GoogleClaims } from './google';
import { identityOf, identityOwner } from './identities';
import { nonceBound } from './nonce';
import { deleteExpiredInvitation } from './invitations';
import { dummyVerify, hashPassword, needsRehash, verifyPassword } from './passwords';
import { familyClientKind, issueSession, revokeAllForUser, revokeFamilyUpdate, type ClientKind, type IssuedSession } from './sessions';
import { findUserByEmail, findUserById, normaliseEmail, type UserRow } from './users';

export interface SessionResult {
  session: IssuedSession;
  user: UserRow;
}

function assertUsable(user: UserRow): void {
  if (user.is_banned === 1 || user.is_active === 0) throw new AppError('auth.errAccountDisabled');
}

// ── login (C-AUTH-01) ───────────────────────────────────
export async function login(
  env: Env,
  input: { email: string; password: string; client: ClientKind; deviceLabel?: string | undefined; ip?: string },
  meta: RequestMeta,
): Promise<SessionResult> {
  const email = normaliseEmail(input.email);
  // Failures count per (e-mail, IP) like UniBooks: every attempt already passed Turnstile, and a per-e-mail lock
  // would let anyone lock a known address out of its own account.
  const guard = outcomeGuard(env, 'login-fail', POLICY.LOGIN_FAIL_LIMIT, `${email}|${input.ip ?? ''}`);
  await guard.check();

  const user = await findUserByEmail(env, email);
  const ok =
    user !== null && user.activated_at !== null
      ? await verifyPassword(input.password, user.password_hash, user.password_params)
      : (await dummyVerify(input.password), false);
  if (!ok || user === null) {
    await guard.fail();
    throw new AppError('auth.errInvalidCredentials');
  }
  assertUsable(user);

  if (needsRehash(user.password_params)) {
    const { hash, params } = await hashPassword(input.password);
    await createDb(env.UNICOU_DB)
      .update(users)
      .set({ passwordHash: hash, passwordParams: params, updatedAt: now() })
      .where(eq(users.id, user.id));
  }
  const session = await issueSession(env, user.id, user.token_version, input.client, { deviceLabel: input.deviceLabel ?? null });
  await audit(env, {
    actorId: user.id,
    action: 'auth.login',
    targetType: 'refresh_family',
    targetId: session.familyId,
    details: { client: input.client },
    ...meta,
  });
  return { session, user };
}

// ── Google sign-in (ported from UniBooks POST /accounts/google) ──
/** Display name from Google's profile: full name, else given + family, else the mailbox's local part; ≤ 50 chars. */
export function googleDisplayName(claims: GoogleClaims, email: string): string {
  const joined = [claims.given_name, claims.family_name].filter((v) => typeof v === 'string' && v.trim() !== '').join(' ');
  const candidates = [claims.name, joined, email.split('@')[0]];
  for (const c of candidates) {
    const v = typeof c === 'string' ? c.trim().replace(/\s+/g, ' ') : '';
    if (v !== '') return Array.from(v).slice(0, 50).join(''); // code points: SQLite's length() counts characters
  }
  return 'User';
}

/**
 * Sign in with a Google ID token (GIS on the web, google_sign_in on native). The token must be for our client id
 * and carry a verified address.
 *  - A user already linked to this Google account (`sub`) signs in, whatever their address is now.
 *  - Otherwise the account with that address is used: an account linked to a different Google identity never signs
 *    in with this one (a recycled Workspace mailbox); a pending invitation (roster / TA, never activated) is claimed.
 *  - No account: a new student account is created, activated, with no password (teachers switch with "become
 *    teacher"), unless the caller (the admin console) asked not to.
 * See providerSignIn.
 * Disabled or banned accounts are refused like a password login. No Turnstile: the Google token is the proof.
 */
export async function googleSignIn(
  env: Env,
  input: {
    credential: string;
    nonce?: string | undefined;
    client: ClientKind;
    deviceLabel?: string | undefined;
    createAccount?: boolean;
  },
  meta: RequestMeta,
): Promise<SessionResult & { created: boolean }> {
  const claims = await verifiedGoogleClaims(env, input.credential, input.nonce);
  const email = normaliseEmail(claims.email ?? '');
  return providerSignIn(
    env,
    { provider: 'google', subject: claims.sub, email, displayName: googleDisplayName(claims, email) },
    input,
    meta,
  );
}

/**
 * A Google ID token for our client id with a verified address, bound to [nonce] when either has one (see nonce.ts),
 * else the matching AppError.
 */
export async function verifiedGoogleClaims(env: Env, credential: string, nonce?: string): Promise<GoogleClaims> {
  const clientId = env.GOOGLE_CLIENT_ID?.trim();
  if (!clientId) {
    console.error(JSON.stringify({ level: 'error', msg: 'Google sign-in is not configured (GOOGLE_CLIENT_ID)' }));
    throw new AppError('auth.errGoogleNotConfigured');
  }
  let claims: GoogleClaims;
  try {
    claims = await verifyGoogleIdToken(credential, clientId);
  } catch (e) {
    if (e instanceof GoogleTokenInvalid) throw new AppError('auth.errGoogleTokenInvalid');
    if (e instanceof GoogleUnavailable) throw new AppError('auth.errGoogleNotConfigured', { status: 503, cause: e });
    throw e;
  }
  if (!(await nonceBound(claims.nonce, nonce, false))) throw new AppError('auth.errGoogleTokenInvalid');
  // An unverified Google address must never sign into the account that owns it here.
  if (typeof claims.email !== 'string' || claims.email.trim() === '' || !googleEmailVerified(claims)) {
    throw new AppError('auth.errGoogleEmailUnverified');
  }
  return claims;
}

/**
 * An Apple identity token for one of our client ids, bound to [nonce] (always required, see nonce.ts), else the
 * matching AppError (SDD §22.15).
 */
export async function verifiedAppleClaims(env: Env, credential: string, nonce: string | undefined): Promise<AppleClaims> {
  const ids = appleAudiences(env);
  if (ids.length === 0) throw new AppError('auth.errAppleNotConfigured');
  let claims: AppleClaims;
  try {
    claims = await verifyAppleIdToken(credential, ids);
  } catch (e) {
    if (e instanceof GoogleTokenInvalid) throw new AppError('auth.errAppleTokenInvalid');
    if (e instanceof GoogleUnavailable) throw new AppError('auth.errAppleNotConfigured', { status: 503, cause: e });
    throw e;
  }
  if (!(await nonceBound(claims.nonce, nonce, true))) throw new AppError('auth.errAppleTokenInvalid');
  return claims;
}

/**
 * Sign in with Apple (SDD §22.15). Same rules as Google: the linked account signs in; else an account with the
 * same verified address is linked (a private relay address matches nothing, so it makes a new account); else a new
 * student account. [name] is what the app received on the first authorisation (Apple sends it only once).
 */
export async function appleSignIn(
  env: Env,
  input: {
    credential: string;
    nonce?: string | undefined;
    name?: string | undefined;
    client: ClientKind;
    deviceLabel?: string | undefined;
    createAccount?: boolean;
  },
  meta: RequestMeta,
): Promise<SessionResult & { created: boolean }> {
  const claims = await verifiedAppleClaims(env, input.credential, input.nonce);
  if (typeof claims.email !== 'string' || claims.email.trim() === '' || !appleEmailVerified(claims)) {
    throw new AppError('auth.errGoogleEmailUnverified');
  }
  const email = normaliseEmail(claims.email);
  const name = input.name?.trim().replace(/\s+/g, ' ');
  const displayName = name ? Array.from(name).slice(0, 50).join('') : (email.split('@')[0] ?? 'User').slice(0, 50) || 'User';
  return providerSignIn(env, { provider: 'apple', subject: claims.sub, email, displayName }, input, meta);
}

/**
 * Sign in with a verified provider identity (Google, Apple; later the school SSO).
 *  - A user already linked to this identity signs in, whatever their address is now.
 *  - Otherwise the account with that (provider-verified) address is used: an account already linked to a different
 *    identity of the same provider never signs in with this one (a recycled mailbox); a pending invitation (a
 *    never-activated row made by a roster import / add / TA invite, or an old unverified self-registration) is
 *    claimed — the verified address proves the mailbox, so the identity is linked, the account activated, its
 *    invitation expiry cleared and any password set by whoever registered it dropped. An invitation already past
 *    its expiry (invite_expires_at) is deleted first, as the cleanup job would, and the sign-in carries on as for
 *    an unknown address.
 *  - No account: a new student account is created, activated, with no password, unless the caller (the admin
 *    console) asked not to.
 * Disabled or banned accounts are refused like a password login. No Turnstile: the provider token is the proof.
 */
export async function providerSignIn(
  env: Env,
  profile: { provider: 'google' | 'apple'; subject: string; email: string; displayName: string },
  input: { client: ClientKind; deviceLabel?: string | undefined; createAccount?: boolean },
  meta: RequestMeta,
): Promise<SessionResult & { created: boolean }> {
  const { provider, subject, email } = profile;
  const db = createDb(env.UNICOU_DB);
  const t = now();
  let created = false;
  const mismatch = provider === 'google' ? 'auth.errGoogleAccountMismatch' : 'auth.errAppleAccountMismatch';

  const linkedId = await identityOwner(env, provider, subject);
  let user = linkedId !== null ? await findUserById(env, linkedId) : await findUserByEmail(env, email);
  if (user !== null && user.activated_at === null && user.invite_expires_at !== null && user.invite_expires_at < t) {
    // An expired invitation is not claimed: it goes (with its enrolments), and this is a sign-in for a new address.
    if ((await deleteExpiredInvitation(env, user.id, 'sign_in')) === 'deleted') user = null;
  }

  if (user === null && input.createAccount === false) throw new AppError('auth.errGoogleNoAccount');
  if (user === null) {
    const id = uuidv7();
    try {
      await db.batch([
        db.insert(users).values({
          id,
          email,
          passwordHash: null,
          passwordParams: null,
          displayName: profile.displayName,
          role: 'student',
          emailVerifiedAt: t,
          activatedAt: t,
          createdAt: t,
          updatedAt: t,
        }),
        db.insert(userIdentities).values({ provider, subject, userId: id, email, createdAt: t }),
      ]);
      created = true;
    } catch (e) {
      if (!isUniqueViolation(e)) throw e; // a concurrent sign-in / registration created it first
    }
    user =
      (await findUserByEmail(env, email)) ?? (await identityOwner(env, provider, subject).then((u) => (u ? findUserById(env, u) : null)));
    if (user === null) throw new AppError(mismatch);
  }

  const current = await identityOf(env, user.id, provider);
  if (current !== null && current !== subject) throw new AppError(mismatch);

  if (user.activated_at === null && user.is_banned === 0 && user.is_active === 1) {
    // Claim a pending row: the verified address proves the mailbox; a password set by whoever registered it does not.
    await db
      .update(users)
      .set({
        passwordHash: null,
        passwordParams: null,
        activatedAt: t,
        inviteExpiresAt: null,
        emailVerifiedAt: sql`COALESCE(${users.emailVerifiedAt}, ${t})`,
        updatedAt: t,
      })
      .where(and(eq(users.id, user.id), isNull(users.activatedAt)));
  }
  assertUsable(user);

  if (current === null) {
    try {
      await db.batch([
        db.insert(userIdentities).values({ provider, subject, userId: user.id, email, createdAt: t }),
        db
          .update(users)
          .set({ emailVerifiedAt: sql`COALESCE(${users.emailVerifiedAt}, ${t})`, updatedAt: t })
          .where(eq(users.id, user.id)),
      ]);
    } catch (e) {
      // The identity is already linked to another row (a race): refuse rather than sign into this one.
      if (isUniqueViolation(e)) throw new AppError(mismatch);
      throw e;
    }
  }
  const fresh = await findUserById(env, user.id);
  if (fresh === null) throw new AppError(mismatch);
  assertUsable(fresh);

  const session = await issueSession(env, fresh.id, fresh.token_version, input.client, { deviceLabel: input.deviceLabel ?? null });
  await audit(env, {
    actorId: fresh.id,
    action: created ? `auth.register_${provider}` : 'auth.login',
    targetType: 'refresh_family',
    targetId: session.familyId,
    details: { client: input.client, method: provider },
    ...meta,
  });
  return { session, user: fresh, created };
}

// ── re-authentication (step-up before a sensitive action) ──
export type ReauthInput =
  { provider: 'google' | 'apple'; credential: string; nonce?: string | undefined } | { provider: 'sso'; password: string };

/**
 * POST /auth/reauth: prove again, with any of this account's sign-in methods, that it is its owner. The session in
 * use is replaced by a new one whose auth_time is now, so actions behind requireRecentSignIn work for a while.
 * A Google / Apple identity of another account (or of none) is refused; it is never linked or merged here.
 */
export async function reauthenticate(
  env: Env,
  auth: { userId: string; familyId: string },
  input: ReauthInput,
  meta: RequestMeta,
): Promise<SessionResult> {
  const guard = outcomeGuard(env, 'reauth-fail', POLICY.REAUTH_FAIL_LIMIT, auth.userId);
  await guard.check();
  const user = await findUserById(env, auth.userId);
  if (user === null) throw new AppError('common.errUnauthorized');
  assertUsable(user);
  if (input.provider === 'sso') {
    if (user.password_hash === null) throw new AppError('auth.errNoPassword');
    if (!(await verifyPassword(input.password, user.password_hash, user.password_params))) {
      await guard.fail();
      throw new AppError('auth.errInvalidCredentials');
    }
  } else {
    const claims =
      input.provider === 'google'
        ? await verifiedGoogleClaims(env, input.credential, input.nonce)
        : await verifiedAppleClaims(env, input.credential, input.nonce);
    if ((await identityOwner(env, input.provider, claims.sub)) !== auth.userId) {
      await guard.fail();
      throw new AppError('auth.errReauthWrongAccount');
    }
  }
  const kind = (await familyClientKind(env, auth.familyId)) ?? 'native';
  const db = createDb(env.UNICOU_DB);
  const session = await issueSession(env, user.id, user.token_version, kind);
  await db.batch([
    revokeFamilyUpdate(db, auth.familyId),
    auditInsert(db, {
      actorId: user.id,
      action: 'auth.reauth',
      targetType: 'refresh_family',
      targetId: session.familyId,
      details: { provider: input.provider },
      ...meta,
    }),
  ]);
  return { session, user };
}

export async function logoutAll(env: Env, userId: string, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  await db.batch([
    ...revokeAllForUser(db, userId),
    auditInsert(db, { actorId: userId, action: 'auth.logout_all', targetType: 'user', targetId: userId, ...meta }),
  ]);
}
