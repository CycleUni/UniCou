/**
 * Passkeys as a second factor (SDD §22.16; ported from UniBooks services/accounts/passkeys.ts). A user registers
 * WebAuthn credentials; a sign-in session (refresh family) that answers a passkey challenge is marked as having passed
 * the second step for POLICY.SECOND_FACTOR_TTL. The admin API asks for it (middleware/secondFactor.ts) from any admin who
 * has a passkey. With ADMIN_PASSKEY_REQUIRED=1 every admin needs two-step verification, and a session signed in with
 * Google, Apple or a school counts like one that passed a passkey.
 *
 * The relying party is the page's origin (the Origin header when it is an allowed origin, else the request's own):
 * App, Admin and API share one origin in production.
 */
import type {
  AuthenticationResponseJSON,
  AuthenticatorTransport,
  RegistrationResponseJSON,
  VerifyAuthenticationResponseOpts,
  VerifyRegistrationResponseOpts,
} from '@simplewebauthn/server';
import { and, eq, gt, sql } from 'drizzle-orm';
import { createDb, sessionSecondFactors, userPasskeys, webauthnChallenges, runBatch, type Database } from '../../db';
import { read, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { audit, type RequestMeta } from '../admin/audit';
import { appleAudiences } from './apple';
import { listIdentities } from './identities';

/** Loaded at the first passkey: its certificate parsers are the slowest thing to start, and few isolates ever see a passkey. */
const library = () => import('@simplewebauthn/server');
const helpers = () => import('@simplewebauthn/server/helpers');

/** Swappable in tests: real WebAuthn responses need a real authenticator. */
export const webauthn = {
  verifyRegistrationResponse: async (o: VerifyRegistrationResponseOpts) => (await library()).verifyRegistrationResponse(o),
  verifyAuthenticationResponse: async (o: VerifyAuthenticationResponseOpts) => (await library()).verifyAuthenticationResponse(o),
};

export interface RelyingParty {
  rpID: string;
  origin: string;
}

const transportsOf = (json: string | null): AuthenticatorTransport[] | undefined =>
  json ? (JSON.parse(json) as AuthenticatorTransport[]) : undefined;

async function saveChallenge(env: Env, userId: string, kind: 'register' | 'verify', challenge: string): Promise<string> {
  const id = uuidv7();
  await createDb(env.UNICOU_DB)
    .insert(webauthnChallenges)
    .values({ id, userId, kind, challenge, expiresAt: now() + POLICY.WEBAUTHN_CHALLENGE_TTL });
  return id;
}

/** Single use: the challenge is deleted as it is read (one answer per challenge). */
async function takeChallenge(env: Env, id: string, userId: string, kind: 'register' | 'verify'): Promise<string> {
  const [row] = await createDb(env.UNICOU_DB)
    .delete(webauthnChallenges)
    .where(
      and(
        eq(webauthnChallenges.id, id),
        eq(webauthnChallenges.userId, userId),
        eq(webauthnChallenges.kind, kind),
        gt(webauthnChallenges.expiresAt, now()),
      ),
    )
    .returning({ challenge: webauthnChallenges.challenge });
  if (row === undefined) throw new AppError('auth.errPasskeyChallenge');
  return row.challenge;
}

export function passkeyCountRead(db: Database, userId: string): Read<number> {
  const count = db
    .select({ n: sql<number>`COUNT(*)` })
    .from(userPasskeys)
    .where(eq(userPasskeys.userId, userId));
  return read([count], ([[row]]) => row?.n ?? 0);
}

async function countPasskeys(env: Env, userId: string): Promise<number> {
  const db = createDb(env.UNICOU_DB);
  return runRead(db, passkeyCountRead(db, userId));
}

export function passkeysRead(db: Database, userId: string) {
  const passkeys = db
    .select({ id: userPasskeys.id, name: userPasskeys.name, created_at: userPasskeys.createdAt, last_used_at: userPasskeys.lastUsedAt })
    .from(userPasskeys)
    .where(eq(userPasskeys.userId, userId))
    .orderBy(userPasskeys.createdAt);
  return read([passkeys], ([rows]) => rows);
}

export async function registrationOptions(env: Env, rp: RelyingParty, user: { id: string; email: string; displayName: string }) {
  const existing = await createDb(env.UNICOU_DB)
    .select({ id: userPasskeys.id, transports: userPasskeys.transports })
    .from(userPasskeys)
    .where(eq(userPasskeys.userId, user.id));
  if (existing.length >= POLICY.PASSKEYS_MAX) throw new AppError('auth.errPasskeyLimit');
  const options = await (
    await library()
  ).generateRegistrationOptions({
    rpName: 'UniCou',
    rpID: rp.rpID,
    userName: user.email,
    userDisplayName: user.displayName,
    userID: (await helpers()).isoUint8Array.fromUTF8String(user.id),
    attestationType: 'none',
    excludeCredentials: existing.map((p) => ({ id: p.id, transports: transportsOf(p.transports) })),
    authenticatorSelection: { residentKey: 'preferred', userVerification: 'required' },
  });
  return { challenge_id: await saveChallenge(env, user.id, 'register', options.challenge), options };
}

export async function verifyRegistration(
  env: Env,
  rp: RelyingParty,
  userId: string,
  input: { challenge_id: string; response: RegistrationResponseJSON; name?: string | undefined },
  meta: RequestMeta,
) {
  const challenge = await takeChallenge(env, input.challenge_id, userId, 'register');
  let result;
  try {
    result = await webauthn.verifyRegistrationResponse({
      response: input.response,
      expectedChallenge: challenge,
      expectedOrigin: rp.origin,
      expectedRPID: rp.rpID,
      requireUserVerification: true,
    });
  } catch {
    throw new AppError('auth.errPasskeyInvalid');
  }
  if (!result.verified) throw new AppError('auth.errPasskeyInvalid');
  const cred = result.registrationInfo.credential;
  const name = input.name?.trim().slice(0, 60) || 'Passkey';
  const transports = cred.transports ?? input.response.response.transports;
  await createDb(env.UNICOU_DB)
    .insert(userPasskeys)
    .values({
      id: cred.id,
      userId,
      publicKey: (await helpers()).isoBase64URL.fromBuffer(cred.publicKey),
      counter: cred.counter,
      transports: transports?.length ? JSON.stringify(transports) : null,
      name,
      createdAt: now(),
    });
  await audit(env, { actorId: userId, action: 'auth.passkey_add', targetType: 'passkey', targetId: cred.id, ...meta });
  return { id: cred.id, name };
}

export async function secondFactorOptions(env: Env, rp: RelyingParty, userId: string) {
  const own = await createDb(env.UNICOU_DB)
    .select({ id: userPasskeys.id, transports: userPasskeys.transports })
    .from(userPasskeys)
    .where(eq(userPasskeys.userId, userId));
  if (own.length === 0) throw new AppError('auth.errSecondFactorEnrolRequired');
  const options = await (
    await library()
  ).generateAuthenticationOptions({
    rpID: rp.rpID,
    userVerification: 'required',
    allowCredentials: own.map((p) => ({ id: p.id, transports: transportsOf(p.transports) })),
  });
  return { challenge_id: await saveChallenge(env, userId, 'verify', options.challenge), options };
}

/**
 * Check an answer to a `verify` challenge against this user's passkeys (the challenge is spent). Answers the write that
 * notes the use, for the caller's batch (in an object: a query is a thenable, and returning it alone would run it).
 */
export async function checkAssertion(
  env: Env,
  rp: RelyingParty,
  userId: string,
  input: { challenge_id: string; response: AuthenticationResponseJSON },
) {
  const challenge = await takeChallenge(env, input.challenge_id, userId, 'verify');
  const db = createDb(env.UNICOU_DB);
  const [pk] = await db
    .select()
    .from(userPasskeys)
    .where(and(eq(userPasskeys.id, input.response.id), eq(userPasskeys.userId, userId)))
    .limit(1);
  if (pk === undefined) throw new AppError('auth.errPasskeyInvalid');
  let result;
  try {
    result = await webauthn.verifyAuthenticationResponse({
      response: input.response,
      expectedChallenge: challenge,
      expectedOrigin: rp.origin,
      expectedRPID: rp.rpID,
      credential: {
        id: pk.id,
        publicKey: (await helpers()).isoBase64URL.toBuffer(pk.publicKey),
        counter: pk.counter,
        transports: transportsOf(pk.transports),
      },
      requireUserVerification: true,
    });
  } catch {
    throw new AppError('auth.errPasskeyInvalid');
  }
  if (!result.verified) throw new AppError('auth.errPasskeyInvalid');
  const used = db
    .update(userPasskeys)
    .set({ counter: result.authenticationInfo.newCounter, lastUsedAt: now() })
    .where(eq(userPasskeys.id, pk.id));
  return { used };
}

/** Answer the challenge with one of the user's passkeys: this sign-in session has passed the second step. */
export async function verifySecondFactor(
  env: Env,
  rp: RelyingParty,
  auth: { userId: string; familyId: string },
  input: { challenge_id: string; response: AuthenticationResponseJSON },
  meta: RequestMeta,
): Promise<{ verified_until: number }> {
  const { used } = await checkAssertion(env, rp, auth.userId, input);
  const db = createDb(env.UNICOU_DB);
  const t = now();
  await runBatch(db, [used, secondFactorInsert(db, auth, { at: t, method: 'passkey' })]);
  await audit(env, { actorId: auth.userId, action: 'auth.second_factor', targetType: 'refresh_family', targetId: auth.familyId, ...meta });
  return { verified_until: t + POLICY.SECOND_FACTOR_TTL };
}

/** `passkey`: the local passkey step. `sign_in`: the session was opened with something other than a password. */
export interface SecondFactor {
  at: number;
  method: 'passkey' | 'sign_in';
}

/** How and when (ms) this sign-in session met two-step verification, or null. */
export function secondFactorRead(db: Database, familyId: string, userId: string): Read<SecondFactor | null> {
  const factor = db
    .select({ at: sessionSecondFactors.verifiedAt, method: sessionSecondFactors.method })
    .from(sessionSecondFactors)
    .where(and(eq(sessionSecondFactors.familyId, familyId), eq(sessionSecondFactors.userId, userId)))
    .limit(1);
  return read([factor], ([[row]]) => row ?? null);
}

/**
 * The one reading of ADMIN_PASSKEY_REQUIRED: the admin API needs two-step verification, so not a password alone. The
 * name is older than the rule: passkey, Google, Apple and school all count (middleware/secondFactor.ts).
 */
export const adminTwoStepRequired = (env: Env): boolean => env.ADMIN_PASSKEY_REQUIRED === '1';

/** Record how a session met two-step verification (with the session itself: issueSession's `also`). */
export function secondFactorInsert(db: Database, session: { userId: string; familyId: string }, { at, method }: SecondFactor) {
  return db
    .insert(sessionSecondFactors)
    .values({ familyId: session.familyId, userId: session.userId, verifiedAt: at, method })
    .onConflictDoUpdate({ target: sessionSecondFactors.familyId, set: { verifiedAt: at, method } });
}

export async function recordSecondFactor(env: Env, session: { userId: string; familyId: string }, factor: SecondFactor): Promise<void> {
  await secondFactorInsert(createDb(env.UNICOU_DB), session, factor);
}

/** Rename a passkey of this user (404 when it is not theirs). */
export async function renamePasskey(
  env: Env,
  userId: string,
  id: string,
  name: string,
  meta: RequestMeta,
): Promise<{ id: string; name: string }> {
  const trimmed = name.trim().slice(0, 60);
  const rows = await createDb(env.UNICOU_DB)
    .update(userPasskeys)
    .set({ name: trimmed })
    .where(and(eq(userPasskeys.id, id), eq(userPasskeys.userId, userId)))
    .returning({ id: userPasskeys.id });
  if (rows.length === 0) throw new AppError('common.errNotFound');
  await audit(env, { actorId: userId, action: 'auth.passkey_rename', targetType: 'passkey', targetId: id, ...meta });
  return { id, name: trimmed };
}

/** The account can also sign in with Google or Apple, and this deployment offers it. */
async function hasProviderSignIn(env: Env, userId: string): Promise<boolean> {
  const linked = (await listIdentities(env, userId)).map((i) => i.provider);
  return (linked.includes('google') && !!env.GOOGLE_CLIENT_ID?.trim()) || (linked.includes('apple') && appleAudiences(env).length > 0);
}

/**
 * Remove a passkey. With ADMIN_PASSKEY_REQUIRED=1 an admin keeps one way in that is not a password: the last passkey goes
 * only when Google or Apple is linked. (A school sign-in does not free it: the school can switch that off at any time.)
 */
export async function deletePasskey(env: Env, user: { id: string; role: string }, id: string, meta: RequestMeta): Promise<void> {
  if (
    user.role === 'admin' &&
    adminTwoStepRequired(env) &&
    (await countPasskeys(env, user.id)) <= 1 &&
    !(await hasProviderSignIn(env, user.id))
  ) {
    throw new AppError('auth.errPasskeyLast');
  }
  const gone = await createDb(env.UNICOU_DB)
    .delete(userPasskeys)
    .where(and(eq(userPasskeys.id, id), eq(userPasskeys.userId, user.id)))
    .returning({ id: userPasskeys.id });
  if (gone.length === 0) return;
  await audit(env, { actorId: user.id, action: 'auth.passkey_remove', targetType: 'passkey', targetId: id, ...meta });
}
