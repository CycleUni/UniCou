/**
 * Account flows (SDD §6, §9.2 AUTH): login, Google / Apple sign-in, re-authentication.
 * E-mail is not sent for now, so there is no self-registration, e-mail verification, activation link or password
 * reset: accounts come from Google / Apple sign-in, which also claims a pending roster / TA invitation.
 * Anti-enumeration (SDD §7 #8): unknown, unactivated (pending invitation) and wrong-password logins look identical.
 */
import { callAuth } from '../../lib/uniauthCall';
import { and, eq, isNull, sql } from 'drizzle-orm';
import { createDb, userIdentities, users, runBatch } from '../../db';
import { readTogether, runRead } from '../../db/read';
import { JwtError, signJwt, verifyJwt } from '../../lib/jwt';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import type { UniAuthExchange, UniAuthUser } from '../../lib/uniauth';
import { now } from '../../lib/time';
import { writeTogether } from '../../lib/writeTogether';
import { outcomeGuard } from '../../middleware/rateLimit';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { isUniqueViolation } from '../roster/members';
import type { AuthenticationResponseJSON } from '@simplewebauthn/server';
import { appleAudiences, appleEmailVerified, verifyAppleIdToken, type AppleClaims } from './apple';
import { googleEmailVerified, GoogleTokenInvalid, GoogleUnavailable, verifyGoogleIdToken, type GoogleClaims } from './google';
import { identityOf, identityOwner, listIdentities } from './identities';
import { nonceBound } from './nonce';
import { applySchoolIdentity } from './schoolIdentity';
import { assertEmailVerified, mirrorUser, syncConsent, uniauthEnabled, unwrapAuth } from './uniauth';
import { checkAssertion, secondFactorInsert, secondFactorRead, type RelyingParty, type SecondFactor } from './passkeys';
import { appPasskeyOrigin, isCeremonyFailure, passkeyResult } from './uniauthPasskeys';
import { deleteExpiredInvitation } from './invitations';
import { dummyVerify, hashPassword, needsRehash, verifyPassword } from './passwords';
import { familyClientKindRead, issueSession, revokeAllForUser, revokeFamilyUpdate, type ClientKind, type IssuedSession } from './sessions';
import { kickUserLiveIfOpen } from '../live/homePresence';
import { settleSelfTeacher } from './selfTeachers';
import { closePendingApplication } from './teacherApplications';
import { findUserByEmail, findUserById, normaliseEmail, userRead, type Me, type UserRow } from './users';

export interface SessionResult {
  session: IssuedSession;
  user: UserRow;
  /** The account's public profile, when the sign-in read it already: the answer then needs no read of its own. */
  me?: Me | undefined;
}

export function assertUsable(user: UserRow): void {
  if (user.is_banned === 1 || user.is_active === 0) throw new AppError('auth.errAccountDisabled');
}

// ── login with a local password (development only: passwordSignInEnabled) ───────────────────────────────────
export async function login(
  env: Env,
  input: {
    email: string;
    password: string;
    client: ClientKind;
    deviceLabel?: string | undefined;
    ip?: string;
  },
  meta: RequestMeta,
): Promise<SessionResult> {
  const email = normaliseEmail(input.email);
  // Failures count per (e-mail, IP) like UniBooks: a per-e-mail lock would
  // let anyone lock a known address out of its own account.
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
  const session = await issueSession(env, user.id, user.token_version, input.client, {
    deviceLabel: input.deviceLabel ?? null,
    also: (db, { familyId }) => [
      auditInsert(db, {
        actorId: user.id,
        action: 'auth.login',
        targetType: 'refresh_family',
        targetId: familyId,
        details: { client: input.client },
        ...meta,
      }),
    ],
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
 * Disabled or banned accounts are refused like a password login.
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
  if (uniauthEnabled(env)) return uniauthIdToken(env, 'google', input, meta);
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
 * student account. [name] is what the app received on the first authorization (Apple sends it only once).
 */
export async function appleSignIn(
  env: Env,
  input: {
    credential: string;
    nonce?: string | undefined;
    name?: string | undefined;
    givenName?: string | undefined;
    familyName?: string | undefined;
    client: ClientKind;
    deviceLabel?: string | undefined;
    createAccount?: boolean;
  },
  meta: RequestMeta,
): Promise<SessionResult & { created: boolean }> {
  if (uniauthEnabled(env)) return uniauthIdToken(env, 'apple', input, meta);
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
 * Disabled or banned accounts are refused like a password login.
 */
export async function providerSignIn(
  env: Env,
  profile: SignInProfile,
  input: { client: ClientKind; deviceLabel?: string | undefined; createAccount?: boolean },
  meta: RequestMeta,
): Promise<SessionResult & { created: boolean }> {
  const { user, created } = await resolveProviderAccount(env, profile, input.createAccount);
  return startProviderSession(
    env,
    user,
    { provider: profile.provider, created, client: input.client, deviceLabel: input.deviceLabel },
    meta,
  );
}

/** The account a verified provider identity signs into (see providerSignIn), creating or claiming it as needed. */
export async function resolveProviderAccount(
  env: Env,
  profile: SignInProfile,
  createAccount: boolean | undefined,
): Promise<{ user: UserRow; created: boolean }> {
  const input = { createAccount };
  const { provider, subject, email } = profile;
  const db = createDb(env.UNICOU_DB);
  const t = now();
  let created = false;
  const mismatch = MISMATCH[provider];

  const linkedId = await identityOwner(env, provider, subject);
  let user = linkedId !== null ? await findUserById(env, linkedId) : await findUserByEmail(env, email);
  if (linkedId === null && user !== null && (profile.linkByEmail === false || (provider === 'school' && user.role === 'admin'))) {
    // The provider is not authoritative for this address (or it is an admin account): never sign into it by e-mail.
    throw new AppError('auth.errSchoolEmailTaken');
  }
  if (linkedId === null && user !== null && user.activated_at !== null && user.email_verified_at === null) {
    // Merging by address needs it verified on both sides: the provider's address is (see the callers), the account's is
    // not (e.g. a school sign-in that named an address outside the school's domains). Otherwise whoever planted that
    // account could be signed into by the real owner of the mailbox. A pending invitation is not this case: it is claimed below.
    throw new AppError(mismatch);
  }
  if (user !== null && user.activated_at === null && user.invite_expires_at !== null && user.invite_expires_at < t) {
    // An expired invitation is not claimed: it goes (with its enrollments), and this is a sign-in for a new address.
    if ((await deleteExpiredInvitation(env, user.id, 'sign_in')) === 'deleted') user = null;
  }

  if (user === null && input.createAccount === false) throw new AppError('auth.errGoogleNoAccount');
  if (user === null) {
    const id = uuidv7();
    try {
      await runBatch(db, [
        db.insert(users).values({
          id,
          email,
          passwordHash: null,
          passwordParams: null,
          displayName: profile.displayName,
          role: profile.school?.teacher === true ? 'teacher' : 'student',
          schoolId: profile.school?.schoolId ?? null,
          defaultStudentNo: profile.school?.studentNo ?? null,
          // A school's address is verified only inside its own e-mail domains; for any other address the school only says
          // what it says, so the account starts unverified and no later sign-in by that address merges into it.
          emailVerifiedAt: provider === 'school' && profile.linkByEmail !== true ? null : t,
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
  if (current !== null && current !== subject) {
    // The address's account holds another identity of this provider: offer to replace it (POST /auth/rebind), which
    // needs one of the account's current sign-in methods — the address alone may be a recycled mailbox. A school
    // account is the school's to change, so there is no offer.
    assertUsable(user);
    if (provider === 'school') throw new AppError(mismatch);
    throw await rebindOffer(env, user, { provider, subject, email, current }, MISMATCH[provider]);
  }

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
      await runBatch(db, [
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
  if (!created && profile.school !== undefined) await applySchoolProfile(env, user, profile.school);
  const fresh = await findUserById(env, user.id);
  if (fresh === null) throw new AppError(mismatch);
  assertUsable(fresh);
  return { user: fresh, created };
}

/** A session for an account a provider identity resolved to (resolveProviderAccount), audited as a sign-in. */
export async function startProviderSession(
  env: Env,
  user: UserRow,
  how: { provider: SignInProfile['provider']; created: boolean; client: ClientKind; deviceLabel?: string | undefined },
  meta: RequestMeta,
): Promise<SessionResult & { created: boolean }> {
  assertUsable(user);
  const session = await issueSession(env, user.id, user.token_version, how.client, {
    deviceLabel: how.deviceLabel ?? null,
    also: (db, s) => [
      auditInsert(db, {
        actorId: user.id,
        action: how.created ? `auth.register_${how.provider}` : 'auth.login',
        targetType: 'refresh_family',
        targetId: s.familyId,
        details: { client: how.client, method: how.provider },
        ...meta,
      }),
      // Not a password: counts as two-step verification when the admin API requires it (middleware/secondFactor.ts).
      secondFactorInsert(db, s, { at: now(), method: 'sign_in' }),
    ],
  });
  return { session, user, created: how.created };
}

/** A verified identity from a sign-in provider (providerSignIn). */
export interface SignInProfile {
  provider: 'google' | 'apple' | 'school';
  subject: string;
  email: string;
  displayName: string;
  /** false: the provider is not authoritative for this address, so it never signs into an existing account by it. */
  linkByEmail?: boolean;
  /** School sign-in (SDD §22.20): what the school's provider says about the person. */
  school?: SchoolProfile;
}

export interface SchoolProfile {
  schoolId: string;
  teacher: boolean;
  studentNo: string | null;
}

const MISMATCH = {
  google: 'auth.errGoogleAccountMismatch',
  apple: 'auth.errAppleAccountMismatch',
  school: 'auth.errSchoolAccountMismatch',
} as const;

/**
 * An existing account signing in with its school: fill in what it lacks (school, student number) and promote a
 * student the school calls staff to teacher (closing a pending teacher application). Never demotes, and never touches
 * an admin.
 */
async function applySchoolProfile(env: Env, user: UserRow, school: SchoolProfile): Promise<void> {
  const set: Partial<typeof users.$inferInsert> = {};
  if (user.school_id === null) set.schoolId = school.schoolId;
  if (user.default_student_no === null && school.studentNo !== null) set.defaultStudentNo = school.studentNo;
  if (school.teacher && user.role === 'student') set.role = 'teacher';
  if (Object.keys(set).length > 0)
    await createDb(env.UNICOU_DB)
      .update(users)
      .set({ ...set, updatedAt: now() })
      .where(eq(users.id, user.id));
  // Also one who had made themselves a teacher: confirmed from here on (SDD §22.108).
  if (school.teacher) await settleSelfTeacher(createDb(env.UNICOU_DB), user.id);
  // The school vouches for the person (SDD §22.33): a pending teacher application has nothing left to review.
  if (set.role === 'teacher') await closePendingApplication(env, user.id, { outcome: 'approved', via: 'sso', actorId: null });
}

// ── rebinding a provider identity after a sign-in conflict (POST /auth/rebind) ──
const REBIND_TTL_S = 600;

interface RebindClaims {
  prv?: unknown;
  subj?: unknown;
  em?: unknown;
  cur?: unknown;
}

/**
 * The 409 for a sign-in whose verified address belongs to an account linked to a different identity of the same
 * provider: a short-lived rebind token (the new identity, and the one it would replace) plus the account's sign-in
 * methods, so the client can ask the user to prove the account with one of them.
 */
async function rebindOffer(
  env: Env,
  user: UserRow,
  identity: { provider: 'google' | 'apple'; subject: string; email: string; current: string },
  code: 'auth.errGoogleAccountMismatch' | 'auth.errAppleAccountMismatch',
): Promise<AppError> {
  const linked = await listIdentities(env, user.id);
  const methods = [...linked.map((i) => i.provider), ...(user.password_hash !== null ? ['sso' as const] : [])];
  const token = await signJwt(
    env.SECRET_KEY,
    'rebind',
    user.id,
    { prv: identity.provider, subj: identity.subject, em: identity.email, cur: identity.current },
    { ttlSeconds: REBIND_TTL_S },
  );
  return new AppError(code, { extra: { rebind_token: token, email: user.email, methods } });
}

/**
 * POST /auth/rebind: after the conflict above, the user proved the account with one of its current sign-in methods
 * ([proof], as for re-authentication): the provider identity it held is replaced by the one from the rebind token,
 * and a session starts. Refused when the token is invalid or stale (the account's identity changed since), when the
 * new identity was linked elsewhere in the meantime, or when the proof is not this account's.
 */
export async function rebindIdentity(
  env: Env,
  input: { token: string; proof: ReauthInput; client: ClientKind; deviceLabel?: string | undefined },
  meta: RequestMeta,
): Promise<SessionResult> {
  if (uniauthEnabled(env)) {
    const au = unwrapAuth(
      await callAuth(() => env.UNICOU_AUTH.rebind({ rebindToken: input.token, proof: uniauthProof(input.proof) }), { name: 'rebind' }),
    );
    const { user: applied, me } = await mirrorSignIn(env, au);
    const { session, user } = await startUniauthSession(env, applied, au.user, 'rebind', input, meta, false, provenAt(au.ctx));
    return { session, user, me };
  }
  let claims: RebindClaims & { sub: string };
  try {
    claims = await verifyJwt<RebindClaims>(env.SECRET_KEY, 'rebind', input.token);
  } catch (e) {
    if (e instanceof JwtError) throw new AppError('auth.errRebindTokenInvalid');
    throw e;
  }
  const { prv: provider, subj: subject, em: email, cur: current } = claims;
  if (
    (provider !== 'google' && provider !== 'apple') ||
    typeof subject !== 'string' ||
    typeof email !== 'string' ||
    typeof current !== 'string'
  ) {
    throw new AppError('auth.errRebindTokenInvalid');
  }
  const mismatch = provider === 'google' ? 'auth.errGoogleAccountMismatch' : 'auth.errAppleAccountMismatch';
  const guard = outcomeGuard(env, 'reauth-fail', POLICY.REAUTH_FAIL_LIMIT, claims.sub);
  await guard.check();
  const user = await findUserById(env, claims.sub);
  if (user === null) throw new AppError('auth.errRebindTokenInvalid');
  assertUsable(user);
  if ((await identityOf(env, user.id, provider)) !== current) throw new AppError('auth.errRebindTokenInvalid');
  if ((await identityOwner(env, provider, subject)) !== null) throw new AppError(mismatch);
  await proveAccountOwner(env, user, input.proof, guard);

  const db = createDb(env.UNICOU_DB);
  const t = now();
  try {
    await runBatch(db, [
      db
        .delete(userIdentities)
        .where(and(eq(userIdentities.userId, user.id), eq(userIdentities.provider, provider), eq(userIdentities.subject, current))),
      db.insert(userIdentities).values({ provider, subject, userId: user.id, email, createdAt: t }),
      auditInsert(db, {
        actorId: user.id,
        action: 'auth.rebind_identity',
        targetType: 'user',
        targetId: user.id,
        details: { provider, proof: input.proof.provider },
        ...meta,
      }),
    ]);
  } catch (e) {
    // Linked elsewhere, or this account's identity changed, between the checks and the write.
    if (isUniqueViolation(e)) throw new AppError(mismatch);
    throw e;
  }
  const fresh = await findUserById(env, user.id);
  if (fresh === null) throw new AppError('auth.errRebindTokenInvalid');
  assertUsable(fresh);
  const session = await issueSession(env, fresh.id, fresh.token_version, input.client, {
    deviceLabel: input.deviceLabel ?? null,
    also: (tx, s) => [
      auditInsert(tx, {
        actorId: fresh.id,
        action: 'auth.login',
        targetType: 'refresh_family',
        targetId: s.familyId,
        details: { client: input.client, method: provider },
        ...meta,
      }),
      // Proven with the password, it is a password sign-in; the new identity counts from its next sign-in on.
      ...(input.proof.provider === 'sso' ? [] : [secondFactorInsert(tx, s, { at: now(), method: 'sign_in' })]),
    ],
  });
  return { session, user: fresh };
}

// ── re-authentication (step-up before a sensitive action) ──
export type ReauthInput =
  { provider: 'google' | 'apple'; credential: string; nonce?: string | undefined } | { provider: 'sso'; password: string };

/** A passkey of the account, answering a challenge of POST /auth/reauth/passkey/options on the page or app at [where]. */
export interface PasskeyProof {
  provider: 'passkey';
  challenge_id: string;
  response: { id: string; response: { clientDataJSON: string } };
  where: RelyingParty;
}

/**
 * [proof] is one of [user]'s own sign-in methods: its password (`sso`), or a fresh Google / Apple token of an
 * identity linked to it. A failure counts against [guard].
 */
async function proveAccountOwner(env: Env, user: UserRow, proof: ReauthInput, guard: { fail: () => Promise<unknown> }): Promise<void> {
  if (proof.provider === 'sso') {
    if (user.password_hash === null) throw new AppError('auth.errNoPassword');
    if (!(await verifyPassword(proof.password, user.password_hash, user.password_params))) {
      await guard.fail();
      throw new AppError('auth.errInvalidCredentials');
    }
    return;
  }
  const claims =
    proof.provider === 'google'
      ? await verifiedGoogleClaims(env, proof.credential, proof.nonce)
      : await verifiedAppleClaims(env, proof.credential, proof.nonce);
  if ((await identityOwner(env, proof.provider, claims.sub)) !== user.id) {
    await guard.fail();
    throw new AppError('auth.errReauthWrongAccount');
  }
}

/** A passkey of the account, AUTH_BACKEND=local. A refused one counts against [guard]; its use is noted. */
async function proveWithPasskey(env: Env, user: UserRow, input: PasskeyProof, guard: { fail: () => Promise<unknown> }): Promise<void> {
  try {
    const { used } = await checkAssertion(env, input.where, user.id, {
      challenge_id: input.challenge_id,
      response: input.response as unknown as AuthenticationResponseJSON,
    });
    await used;
  } catch (e) {
    if (e instanceof AppError && e.code === 'auth.errPasskeyInvalid') await guard.fail();
    throw e;
  }
}

/**
 * The same proof, checked by UniAuth (AUTH_BACKEND=uniauth: the mirror row has no password and no identities). Answers
 * the account's token version, which the new session records.
 */
async function proveWithUniauth(
  env: Env,
  user: UserRow,
  input: ReauthInput | PasskeyProof,
  guard: { fail: () => Promise<unknown> },
): Promise<number> {
  const proof =
    input.provider === 'passkey'
      ? { type: 'passkey' as const, challengeId: input.challenge_id, response: input.response, origin: input.where.origin }
      : uniauthProof(input);
  const r = await callAuth(() => env.UNICOU_AUTH.reauthProof({ userId: user.id, proof }), { name: 'reauthProof' });
  // A passkey UniAuth refuses (another account's, or a ceremony that does not check out) counts like a wrong password.
  if (!r.ok && input.provider === 'passkey' && isCeremonyFailure(r.code)) await guard.fail();
  if (!r.ok && r.code === 'auth.errIdTokenInvalid') {
    throw new AppError(input.provider === 'apple' ? 'auth.errAppleTokenInvalid' : 'auth.errGoogleTokenInvalid');
  }
  if (!r.ok && r.code === 'auth.errInvalidCredentials') {
    await guard.fail();
    if (input.provider !== 'sso') throw new AppError('auth.errReauthWrongAccount');
  }
  const { user: au } = passkeyResult(r);
  if (au.id !== user.id) throw new AppError('auth.errReauthWrongAccount');
  assertEmailVerified(au);
  return au.tokenVersion;
}

function uniauthProof(p: ReauthInput) {
  return p.provider === 'sso'
    ? { type: 'password' as const, password: p.password }
    : { type: p.provider, credential: p.credential, ...(p.nonce === undefined ? {} : { nonce: p.nonce }) };
}

/** A new sign-in on CycleUni's own page (`account_center`): its one-time code, redeemed with PKCE. */
export interface AccountCenterProof {
  provider: 'account_center';
  code: string;
  code_verifier: string;
  redirect_uri: string;
}

/**
 * The code of a fresh sign-in on CycleUni's page proves the account when it is this one's. Nothing is written for another
 * account. UniAuth's word on when it was signed in is checked here: the browser chooses what it asks UniAuth for.
 */
async function proveWithUniauthCode(env: Env, user: UserRow, input: AccountCenterProof, guard: { fail: () => Promise<unknown> }) {
  const { user: au, ctx } = unwrapAuth(
    await callAuth(
      () => env.UNICOU_AUTH.exchangeCode({ code: input.code, codeVerifier: input.code_verifier, redirectUri: input.redirect_uri }),
      { name: 'exchangeCode' },
    ),
  );
  if (au.id !== user.id) {
    await guard.fail();
    throw new AppError('auth.errReauthWrongAccount');
  }
  assertEmailVerified(au);
  if (ctx === undefined || now() - ctx.authTime > POLICY.REAUTH_CODE_MAX_AGE) throw new AppError('auth.errSignInCodeInvalid');
  return { tokenVersion: au.tokenVersion, proven: provenAt(ctx) };
}

/**
 * POST /auth/reauth: prove again, with any of this account's sign-in methods, that it is its owner. The session in
 * use is replaced by a new one whose auth_time is now, so actions behind requireRecentSignIn work for a while.
 * A Google / Apple identity of another account (or of none) is refused; it is never linked or merged here.
 */
export async function reauthenticate(
  env: Env,
  auth: { userId: string; familyId: string },
  input: ReauthInput | PasskeyProof | AccountCenterProof,
  meta: RequestMeta,
): Promise<SessionResult> {
  const guard = outcomeGuard(env, 'reauth-fail', POLICY.REAUTH_FAIL_LIMIT, auth.userId);
  await guard.check();
  const db = createDb(env.UNICOU_DB);
  const { user, kind, before } = await runRead(
    db,
    readTogether({
      user: userRead(db, auth.userId),
      kind: familyClientKindRead(db, auth.familyId),
      before: secondFactorRead(db, auth.familyId, auth.userId),
    }),
  );
  if (user === null) throw new AppError('common.errUnauthorized');
  assertUsable(user);
  let authTokenVersion: number | undefined;
  // When something other than a password proved it. CycleUni's page also takes a password, so there UniAuth says.
  let proven = input.provider === 'google' || input.provider === 'apple' ? now() : undefined;
  if (input.provider === 'account_center') {
    if (!uniauthEnabled(env)) throw new AppError('auth.errSignInCodeInvalid');
    ({ tokenVersion: authTokenVersion, proven } = await proveWithUniauthCode(env, user, input, guard));
  } else if (uniauthEnabled(env)) {
    authTokenVersion = await proveWithUniauth(env, user, input, guard);
    if (input.provider === 'passkey') proven = now();
  } else if (input.provider === 'passkey') {
    await proveWithPasskey(env, user, input, guard);
    proven = now();
  } else await proveAccountOwner(env, user, input, guard);
  // Anything but a password proves the session anew. After a password it keeps what it was opened with, at its old time; a local
  // passkey step is not kept (it is asked again in the new session).
  const kept = before !== null && (uniauthEnabled(env) || before.method === 'sign_in') ? before : null;
  // A local passkey is the second step itself; anything else is recorded as how this session was opened.
  const method = input.provider === 'passkey' && !uniauthEnabled(env) ? 'passkey' : 'sign_in';
  const factor: SecondFactor | null = proven === undefined ? kept : { at: proven, method };
  const session = await issueSession(env, user.id, user.token_version, kind ?? 'native', {
    ...(authTokenVersion === undefined ? {} : { authTokenVersion }),
    also: (tx, s) => [
      ...(factor === null ? [] : [secondFactorInsert(tx, s, factor)]),
      revokeFamilyUpdate(tx, auth.familyId),
      auditInsert(tx, {
        actorId: user.id,
        action: 'auth.reauth',
        targetType: 'refresh_family',
        targetId: s.familyId,
        details: { provider: input.provider },
        ...meta,
      }),
    ],
  });
  return { session, user };
}

/** [homeLiveUntil]: as the sign-in check of this request read it. */
export async function logoutAll(env: Env, userId: string, homeLiveUntil: number | null, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  await writeTogether(db, [
    ...revokeAllForUser(db, userId),
    auditInsert(db, { actorId: userId, action: 'auth.logout_all', targetType: 'user', targetId: userId, ...meta }),
  ]);
  await kickUserLiveIfOpen(env, userId, homeLiveUntil, 4001);
}

// ── through UniAuth (AUTH_BACKEND=uniauth, see uniauth.ts) ──
/**
 * Redeem a one-time code from CycleUni's page: the account here (created or refreshed, its school applied).
 * [signedOutAt]: when this browser signed out of UniCou (lib/signedOut.ts). A sign-in at CycleUni from before that is the last
 * person's, so it opens nothing.
 */
export async function redeemUniauthCode(
  env: Env,
  input: { code: string; codeVerifier: string; redirectUri: string; signedOutAt?: number | undefined },
) {
  const res = unwrapAuth(
    await callAuth(
      () => env.UNICOU_AUTH.exchangeCode({ code: input.code, codeVerifier: input.codeVerifier, redirectUri: input.redirectUri }),
      { name: 'exchangeCode' },
    ),
  );
  if (input.signedOutAt !== undefined && (res.ctx?.authTime ?? 0) <= input.signedOutAt) throw new AppError('auth.errSignInCodeInvalid');
  return { res, ...(await mirrorSignIn(env, res)) };
}

/** The account here for someone UniAuth has just signed in: created or refreshed, its consent and its school applied. */
async function mirrorSignIn(env: Env, res: UniAuthExchange): Promise<{ user: UserRow; created: boolean; me?: Me | undefined }> {
  const { user: mirrored, created, profile } = await mirrorUser(env, res.user);
  const stale = await syncConsent(env, mirrored, res.consentsRequired);
  const user = await applySchoolIdentity(env, mirrored, res.ctx, stale);
  // Another row than before: its school or role may be another one too, which [profile] was read for.
  return { user, created, me: user === mirrored ? profile?.(user) : undefined };
}

/**
 * When a sign-in through UniAuth was proven with something other than a password (passkey, Google, Apple, school), else
 * undefined. UniAuth names the methods in `amr` and gives the session's sign-in time, never later than the method itself,
 * so this lapses early, never late.
 */
export const provenAt = (ctx: UniAuthExchange['ctx']): number | undefined =>
  ctx?.passkeyAt ?? (ctx?.amr.some((m) => m !== 'pwd') ? ctx.authTime : undefined);

/** [proven]: see provenAt; what the admin API may ask for (middleware/secondFactor.ts). */
export async function startUniauthSession(
  env: Env,
  user: UserRow,
  au: Pick<UniAuthUser, 'tokenVersion'>,
  method: string,
  input: { client: ClientKind; deviceLabel?: string | undefined },
  meta: RequestMeta,
  created = false,
  proven?: number,
): Promise<SessionResult & { created: boolean }> {
  assertUsable(user); // bans and local deactivation stay UniCou's
  const session = await issueSession(env, user.id, user.token_version, input.client, {
    deviceLabel: input.deviceLabel ?? null,
    authTokenVersion: au.tokenVersion,
    also: (db, s) => [
      auditInsert(db, {
        actorId: user.id,
        action: created ? `auth.register_${method}` : 'auth.login',
        targetType: 'refresh_family',
        targetId: s.familyId,
        details: { client: input.client, method, via: 'uniauth' },
        ...meta,
      }),
      ...(proven === undefined ? [] : [secondFactorInsert(db, s, { at: proven, method: 'sign_in' })]),
    ],
  });
  return { session, user, created };
}

async function uniauthIdToken(
  env: Env,
  provider: 'google' | 'apple',
  input: {
    credential: string;
    nonce?: string | undefined;
    name?: string | undefined;
    givenName?: string | undefined;
    familyName?: string | undefined;
    client: ClientKind;
    deviceLabel?: string | undefined;
  },
  meta: RequestMeta,
): Promise<SessionResult & { created: boolean }> {
  const res = unwrapAuth(
    await callAuth(
      () =>
        env.UNICOU_AUTH.signInWithIdToken({
          provider,
          credential: input.credential,
          nonce: input.nonce,
          name: input.name,
          givenName: input.givenName,
          familyName: input.familyName,
        }),
      { name: 'signInWithIdToken' },
    ),
  );
  const { user, created, me } = await mirrorSignIn(env, res);
  return { ...(await startUniauthSession(env, user, res.user, provider, input, meta, created, provenAt(res.ctx))), me };
}

/** POST /auth/passkey/options: a challenge any passkey of CycleUni may answer (waits 10 minutes, works once). */
export async function passkeySignInOptions(env: Env) {
  const r = passkeyResult(await callAuth(() => env.UNICOU_AUTH.passkeyLoginOptions({}), { name: 'passkeyLoginOptions' }));
  return { challenge_id: r.challengeId, options: r.options };
}

/** POST /auth/passkey: a passkey alone signs in, also to an account with two-step verification on. */
export async function passkeySignIn(
  env: Env,
  input: {
    challengeId: string;
    response: { response: { clientDataJSON: string } };
    client: ClientKind;
    deviceLabel?: string | undefined;
  },
  meta: RequestMeta,
): Promise<SessionResult & { created: boolean }> {
  const origin = appPasskeyOrigin(input.response.response.clientDataJSON);
  const res = passkeyResult(
    await callAuth(() => env.UNICOU_AUTH.signInWithPasskey({ challengeId: input.challengeId, response: input.response, origin }), {
      name: 'signInWithPasskey',
    }),
  );
  const { user, created, me } = await mirrorSignIn(env, res);
  return { ...(await startUniauthSession(env, user, res.user, 'passkey', input, meta, created, provenAt(res.ctx))), me };
}

/**
 * POST /auth/uniauth/exchange: the browser signed in on CycleUni's own page and came back with a one-time code (PKCE).
 * On the web it is the only way to bring a passkey along.
 */
export async function uniauthCodeSignIn(
  env: Env,
  input: {
    code: string;
    codeVerifier: string;
    redirectUri: string;
    client: ClientKind;
    deviceLabel?: string | undefined;
    signedOutAt?: number | undefined;
  },
  meta: RequestMeta,
): Promise<SessionResult & { created: boolean }> {
  const { res, user, created, me } = await redeemUniauthCode(env, input);
  return { ...(await startUniauthSession(env, user, res.user, 'account_center', input, meta, created, provenAt(res.ctx))), me };
}
