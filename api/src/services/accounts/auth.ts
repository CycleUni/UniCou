/**
 * Account flows (SDD §6, §9.2 AUTH): register, verify e-mail, login, activation, password change.
 * Anti-enumeration (SDD §7 #8): unknown, unactivated and wrong-password logins look identical;
 * register and activation-resend never reveal whether the e-mail exists.
 */
import { and, eq, isNull, sql } from 'drizzle-orm';
import { createDb, userIdentities, users } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { hitLimit, outcomeGuard } from '../../middleware/rateLimit';
import { audit, auditInsert, type RequestMeta } from '../admin/audit';
import { isUniqueViolation } from '../roster/members';
import { enqueueEmail } from '../notify/enqueue';
import { appleClientIds, appleEmailVerified, verifyAppleIdToken, type AppleClaims } from './apple';
import { googleEmailVerified, GoogleTokenInvalid, GoogleUnavailable, verifyGoogleIdToken, type GoogleClaims } from './google';
import { identityOf, identityOwner } from './identities';
import { consumeOneTimeToken, consumeTokenQuery, peekOneTimeToken } from './oneTimeTokens';
import { assertPasswordNotSimilar } from './passwordRules';
import { dummyVerify, hashPassword, needsRehash, verifyPassword } from './passwords';
import { familyClientKind, issueSession, revokeAllForUser, type ClientKind, type IssuedSession } from './sessions';
import { findUserByEmail, findUserById, normaliseEmail, type UserRow } from './users';

export interface SessionResult {
  session: IssuedSession;
  user: UserRow;
}

// ── register (S-AUTH-01, T-AUTH-01) ─────────────────────
export async function register(
  env: Env,
  input: { email: string; password: string; displayName: string; isTeacher: boolean },
): Promise<void> {
  const email = normaliseEmail(input.email);
  assertPasswordNotSimilar(input.password, { email, displayName: input.displayName });
  const existing = await findUserByEmail(env, email);
  if (existing !== null) {
    await dummyVerify(input.password); // equalise timing with the hashing path
    // Imported-but-unactivated accounts get a fresh activation link; activated accounts get nothing.
    if (existing.activated_at === null && existing.is_banned === 0) await enqueueEmail(env, 'activate', existing.id);
    return;
  }
  const { hash, params } = await hashPassword(input.password);
  const id = uuidv7();
  const t = now();
  try {
    await createDb(env.UNICOU_DB)
      .insert(users)
      .values({
        id,
        email,
        passwordHash: hash,
        passwordParams: params,
        displayName: input.displayName,
        // Self-registered teachers are usable at once (no admin approval).
        role: input.isTeacher ? 'teacher' : 'student',
        createdAt: t,
        updatedAt: t,
      });
  } catch (e) {
    if (isUniqueViolation(e)) return; // concurrent registration with the same e-mail
    throw e;
  }
  await enqueueEmail(env, 'verify_email', id);
}

// ── verify e-mail ───────────────────────────────────────
export async function verifyEmail(env: Env, token: string): Promise<void> {
  const userId = await consumeOneTimeToken(env, token, 'verify_email');
  if (userId === null) throw new AppError('auth.errInvalidToken');
  const t = now();
  await createDb(env.UNICOU_DB)
    .update(users)
    .set({
      emailVerifiedAt: sql`COALESCE(${users.emailVerifiedAt}, ${t})`,
      activatedAt: sql`COALESCE(${users.activatedAt}, ${t})`,
      updatedAt: t,
    })
    .where(eq(users.id, userId));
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
 *    in with this one (a recycled Workspace mailbox); a never-activated row (self-registered without verifying, or
 *    roster-imported) is claimed: the verified Google address proves the mailbox, so any password set by whoever
 *    registered it is dropped and the account is activated.
 *  - No account: a new student account is created, activated, with no password (they can set one via "forgot
 *    password"; teachers switch with "become teacher"), unless the caller (the admin console) asked not to.
 * Disabled or banned accounts are refused like a password login. No Turnstile: the Google token is the proof.
 */
export async function googleSignIn(
  env: Env,
  input: { credential: string; client: ClientKind; deviceLabel?: string | undefined; createAccount?: boolean },
  meta: RequestMeta,
): Promise<SessionResult & { created: boolean }> {
  const claims = await verifiedGoogleClaims(env, input.credential);
  const email = normaliseEmail(claims.email ?? '');
  return providerSignIn(
    env,
    { provider: 'google', subject: claims.sub, email, displayName: googleDisplayName(claims, email) },
    input,
    meta,
  );
}

/** A Google ID token for our client id with a verified address, else the matching AppError. */
export async function verifiedGoogleClaims(env: Env, credential: string): Promise<GoogleClaims> {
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
  // An unverified Google address must never sign into the account that owns it here.
  if (typeof claims.email !== 'string' || claims.email.trim() === '' || !googleEmailVerified(claims)) {
    throw new AppError('auth.errGoogleEmailUnverified');
  }
  return claims;
}

/** An Apple identity token for one of our client ids, else the matching AppError (SDD §22.15). */
export async function verifiedAppleClaims(env: Env, credential: string): Promise<AppleClaims> {
  const ids = appleClientIds(env.APPLE_CLIENT_IDS);
  if (ids.length === 0) throw new AppError('auth.errAppleNotConfigured');
  try {
    return await verifyAppleIdToken(credential, ids);
  } catch (e) {
    if (e instanceof GoogleTokenInvalid) throw new AppError('auth.errAppleTokenInvalid');
    if (e instanceof GoogleUnavailable) throw new AppError('auth.errAppleNotConfigured', { status: 503, cause: e });
    throw e;
  }
}

/**
 * Sign in with Apple (SDD §22.15). Same rules as Google: the linked account signs in; else an account with the
 * same verified address is linked (a private relay address matches nothing, so it makes a new account); else a new
 * student account. [name] is what the app received on the first authorisation (Apple sends it only once).
 */
export async function appleSignIn(
  env: Env,
  input: { credential: string; name?: string | undefined; client: ClientKind; deviceLabel?: string | undefined; createAccount?: boolean },
  meta: RequestMeta,
): Promise<SessionResult & { created: boolean }> {
  const claims = await verifiedAppleClaims(env, input.credential);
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
 *    identity of the same provider never signs in with this one (a recycled mailbox); a never-activated row
 *    (self-registered without verifying, or roster-imported) is claimed — the verified address proves the mailbox,
 *    so any password set by whoever registered it is dropped and the account is activated.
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

// ── activation (D-13) ───────────────────────────────────
export async function activate(
  env: Env,
  input: { token: string; password: string; client: ClientKind; deviceLabel?: string | undefined },
): Promise<SessionResult> {
  // Read, check, then consume in the same batch as the write: a refused password or a failed write keeps the link.
  const token = await peekOneTimeToken(env, input.token, 'activate');
  if (token === null) throw new AppError('auth.errInvalidToken');
  const pending = await findUserById(env, token.userId);
  if (pending === null) throw new AppError('auth.errInvalidToken');
  assertPasswordNotSimilar(input.password, { email: pending.email, displayName: pending.display_name });
  const { hash, params } = await hashPassword(input.password);
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const [consumed] = await db.batch([
    consumeTokenQuery(db, token.tokenHash, 'activate', t),
    db
      .update(users)
      .set({
        passwordHash: hash,
        passwordParams: params,
        activatedAt: sql`COALESCE(${users.activatedAt}, ${t})`,
        emailVerifiedAt: sql`COALESCE(${users.emailVerifiedAt}, ${t})`,
        updatedAt: t,
      })
      .where(and(eq(users.id, token.userId), tokenSpentAt(token.tokenHash, t))),
  ]);
  if (consumed.length === 0) throw new AppError('auth.errInvalidToken');
  const user = await findUserById(env, token.userId);
  if (user === null) throw new AppError('auth.errInvalidToken');
  assertUsable(user);
  const session = await issueSession(env, user.id, user.token_version, input.client, { deviceLabel: input.deviceLabel ?? null });
  return { session, user };
}

export async function resendActivation(env: Env, emailRaw: string, ip = ''): Promise<void> {
  const email = normaliseEmail(emailRaw);
  if (!(await mailAllowed(env, email, ip))) return;
  const user = await findUserByEmail(env, email);
  if (user !== null && user.activated_at === null && user.is_banned === 0) await enqueueEmail(env, 'activate', user.id);
}

// ── password change (C-AUTH-02) ─────────────────────────
export async function changePassword(
  env: Env,
  input: { userId: string; familyId: string; current: string; next: string; authTime: number },
  meta: RequestMeta,
): Promise<SessionResult> {
  const guard = outcomeGuard(env, 'password-change-fail', POLICY.PASSWORD_CHANGE_FAIL_LIMIT, input.userId);
  await guard.check();
  const user = await findUserById(env, input.userId);
  if (user === null) throw new AppError('common.errUnauthorized');
  // A Google-only account has no password to change; "forgot password" sets one through the mailbox.
  if (user.password_hash === null) throw new AppError('auth.errNoPassword');
  if (!(await verifyPassword(input.current, user.password_hash, user.password_params))) {
    await guard.fail();
    throw new AppError('auth.errInvalidCredentials');
  }
  assertPasswordNotSimilar(input.next, { email: user.email, displayName: user.display_name }, 'new_password');
  const kind = (await familyClientKind(env, input.familyId)) ?? 'native';
  const { hash, params } = await hashPassword(input.next);
  const db = createDb(env.UNICOU_DB);
  await db.batch([
    db.update(users).set({ passwordHash: hash, passwordParams: params, updatedAt: now() }).where(eq(users.id, user.id)),
    ...revokeAllForUser(db, user.id),
    auditInsert(db, { actorId: user.id, action: 'auth.password_change', targetType: 'user', targetId: user.id, ...meta }),
  ]);
  const fresh = await findUserById(env, user.id);
  if (fresh === null) throw new AppError('common.errUnauthorized');
  // Old sessions are gone; keep this device signed in with a new family on the same channel.
  const session = await issueSession(env, fresh.id, fresh.token_version, kind, { authTime: input.authTime });
  return { session, user: fresh };
}

export async function logoutAll(env: Env, userId: string, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  await db.batch([
    ...revokeAllForUser(db, userId),
    auditInsert(db, { actorId: userId, action: 'auth.logout_all', targetType: 'user', targetId: userId, ...meta }),
  ]);
}

// ── forgot / reset password (C-AUTH-04) ─────────────────
/**
 * Never reveals whether the e-mail exists (SDD §7 #8): the caller always answers 202. Activated
 * accounts get a reset link; never-activated ones get a fresh activation link instead (same outcome
 * for the user: a link to set a password). Limited like UniBooks (see mailAllowed), shared with resend.
 */
export async function forgotPassword(env: Env, emailRaw: string, ip = ''): Promise<void> {
  const email = normaliseEmail(emailRaw);
  if (!(await mailAllowed(env, email, ip))) return;
  const user = await findUserByEmail(env, email);
  if (user === null || user.is_banned === 1 || user.is_active === 0) return;
  await enqueueEmail(env, user.activated_at === null ? 'activate' : 'reset_password', user.id);
}

/**
 * Consume the link, set the password, and sign the user out everywhere (token_version + 1, all refresh
 * families revoked) — a reset usually means the old password may be compromised. No session is issued:
 * the client signs in with the new password.
 */
export async function resetPassword(env: Env, input: { token: string; password: string }, meta: RequestMeta): Promise<void> {
  const token = await peekOneTimeToken(env, input.token, 'reset_password');
  if (token === null) throw new AppError('auth.errInvalidToken');
  const user = await findUserById(env, token.userId);
  if (user === null) throw new AppError('auth.errInvalidToken');
  assertPasswordNotSimilar(input.password, { email: user.email, displayName: user.display_name });
  const userId = token.userId;
  const { hash, params } = await hashPassword(input.password);
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const [consumed] = await db.batch([
    consumeTokenQuery(db, token.tokenHash, 'reset_password', t),
    db
      .update(users)
      .set({ passwordHash: hash, passwordParams: params, emailVerifiedAt: sql`COALESCE(${users.emailVerifiedAt}, ${t})`, updatedAt: t })
      .where(and(eq(users.id, userId), tokenSpentAt(token.tokenHash, t))),
    ...revokeAllForUser(db, userId),
    auditInsert(db, { actorId: userId, action: 'auth.password_reset', targetType: 'user', targetId: userId, ...meta }),
  ]);
  if (consumed.length === 0) throw new AppError('auth.errInvalidToken');
}

/** This request spent the token (consumed at exactly [at], in the same batch): guards the write that follows it. */
const tokenSpentAt = (tokenHash: string, at: number) =>
  sql`EXISTS (SELECT 1 FROM one_time_tokens WHERE token_hash = ${tokenHash} AND consumed_at = ${at})`;

/**
 * Reset / activation mail (UniBooks' design): a tight limit per (e-mail, IP) pair and a looser one per e-mail, both
 * silent — over the limit nothing is sent and the caller still answers 202, so a stranger can neither flood a
 * mailbox nor learn anything, and cannot spend the owner's own allowance from another network.
 */
async function mailAllowed(env: Env, email: string, ip: string): Promise<boolean> {
  try {
    await hitLimit(env, 'mail-send-pair', POLICY.MAIL_SEND_LIMIT, `${email}|${ip}`);
    await hitLimit(env, 'mail-send', POLICY.MAIL_SEND_EMAIL_LIMIT, email);
    return true;
  } catch (e) {
    if (e instanceof AppError && e.code === 'common.errThrottled') return false;
    throw e;
  }
}
