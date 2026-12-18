/**
 * Passkeys as a second factor (SDD §22.16; ported from UniBooks services/accounts/passkeys.ts). A user registers
 * WebAuthn credentials; a sign-in session (refresh family) that answers a passkey challenge is marked as having passed
 * the second step for POLICY.SECOND_FACTOR_TTL. The admin API asks for it (middleware/secondFactor.ts): from any admin
 * who has a passkey, and from every admin when ADMIN_PASSKEY_REQUIRED=1.
 *
 * The relying party is the page's origin (the Origin header when it is an allowed origin, else the request's own):
 * App, Admin and API share one origin in production.
 */
import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
  type AuthenticationResponseJSON,
  type AuthenticatorTransport,
  type RegistrationResponseJSON,
} from '@simplewebauthn/server';
import { isoBase64URL, isoUint8Array } from '@simplewebauthn/server/helpers';
import { and, eq, gt, sql } from 'drizzle-orm';
import { createDb, sessionSecondFactors, userPasskeys, webauthnChallenges, runBatch } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { audit, type RequestMeta } from '../admin/audit';

/** Swappable in tests: real WebAuthn responses need a real authenticator. */
export const webauthn = { verifyRegistrationResponse, verifyAuthenticationResponse };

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

export async function countPasskeys(env: Env, userId: string): Promise<number> {
  const [r] = await createDb(env.UNICOU_DB)
    .select({ n: sql<number>`COUNT(*)` })
    .from(userPasskeys)
    .where(eq(userPasskeys.userId, userId));
  return r?.n ?? 0;
}

export async function listPasskeys(env: Env, userId: string) {
  return createDb(env.UNICOU_DB)
    .select({ id: userPasskeys.id, name: userPasskeys.name, created_at: userPasskeys.createdAt, last_used_at: userPasskeys.lastUsedAt })
    .from(userPasskeys)
    .where(eq(userPasskeys.userId, userId))
    .orderBy(userPasskeys.createdAt);
}

export async function registrationOptions(env: Env, rp: RelyingParty, user: { id: string; email: string; displayName: string }) {
  const existing = await createDb(env.UNICOU_DB)
    .select({ id: userPasskeys.id, transports: userPasskeys.transports })
    .from(userPasskeys)
    .where(eq(userPasskeys.userId, user.id));
  if (existing.length >= POLICY.PASSKEYS_MAX) throw new AppError('auth.errPasskeyLimit');
  const options = await generateRegistrationOptions({
    rpName: 'UniCou',
    rpID: rp.rpID,
    userName: user.email,
    userDisplayName: user.displayName,
    userID: isoUint8Array.fromUTF8String(user.id),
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
      publicKey: isoBase64URL.fromBuffer(cred.publicKey),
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
  const options = await generateAuthenticationOptions({
    rpID: rp.rpID,
    userVerification: 'required',
    allowCredentials: own.map((p) => ({ id: p.id, transports: transportsOf(p.transports) })),
  });
  return { challenge_id: await saveChallenge(env, userId, 'verify', options.challenge), options };
}

/** Answer the challenge with one of the user's passkeys: this sign-in session has passed the second step. */
export async function verifySecondFactor(
  env: Env,
  rp: RelyingParty,
  auth: { userId: string; familyId: string },
  input: { challenge_id: string; response: AuthenticationResponseJSON },
  meta: RequestMeta,
): Promise<{ verified_until: number }> {
  const challenge = await takeChallenge(env, input.challenge_id, auth.userId, 'verify');
  const db = createDb(env.UNICOU_DB);
  const [pk] = await db
    .select()
    .from(userPasskeys)
    .where(and(eq(userPasskeys.id, input.response.id), eq(userPasskeys.userId, auth.userId)))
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
        publicKey: isoBase64URL.toBuffer(pk.publicKey),
        counter: pk.counter,
        transports: transportsOf(pk.transports),
      },
      requireUserVerification: true,
    });
  } catch {
    throw new AppError('auth.errPasskeyInvalid');
  }
  if (!result.verified) throw new AppError('auth.errPasskeyInvalid');
  const t = now();
  await runBatch(db, [
    db.update(userPasskeys).set({ counter: result.authenticationInfo.newCounter, lastUsedAt: t }).where(eq(userPasskeys.id, pk.id)),
    db
      .insert(sessionSecondFactors)
      .values({ familyId: auth.familyId, userId: auth.userId, verifiedAt: t })
      .onConflictDoUpdate({ target: sessionSecondFactors.familyId, set: { verifiedAt: t } }),
  ]);
  await audit(env, { actorId: auth.userId, action: 'auth.second_factor', targetType: 'refresh_family', targetId: auth.familyId, ...meta });
  return { verified_until: t + POLICY.SECOND_FACTOR_TTL };
}

/** When this sign-in session passed the passkey step (ms), or null. */
export async function secondFactorVerifiedAt(env: Env, familyId: string, userId: string): Promise<number | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ at: sessionSecondFactors.verifiedAt })
    .from(sessionSecondFactors)
    .where(and(eq(sessionSecondFactors.familyId, familyId), eq(sessionSecondFactors.userId, userId)))
    .limit(1);
  return row?.at ?? null;
}

/**
 * The one reading of ADMIN_PASSKEY_REQUIRED: the admin API needs a passkey. What counts as one depends on who owns the
 * accounts, which middleware/secondFactor.ts decides.
 */
export const adminPasskeyRequired = (env: Env): boolean => env.ADMIN_PASSKEY_REQUIRED === '1';

/** Mark a session as having passed the passkey step at [verifiedAt] (ms). */
export async function recordSecondFactor(env: Env, session: { userId: string; familyId: string }, verifiedAt: number): Promise<void> {
  await createDb(env.UNICOU_DB)
    .insert(sessionSecondFactors)
    .values({ familyId: session.familyId, userId: session.userId, verifiedAt })
    .onConflictDoUpdate({ target: sessionSecondFactors.familyId, set: { verifiedAt } });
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

/** Remove a passkey; an admin who must have one keeps the last (ADMIN_PASSKEY_REQUIRED). */
export async function deletePasskey(env: Env, user: { id: string; role: string }, id: string, meta: RequestMeta): Promise<void> {
  const n = await countPasskeys(env, user.id);
  if (n <= 1 && user.role === 'admin' && adminPasskeyRequired(env)) throw new AppError('auth.errPasskeyLast');
  await createDb(env.UNICOU_DB)
    .delete(userPasskeys)
    .where(and(eq(userPasskeys.id, id), eq(userPasskeys.userId, user.id)));
  await audit(env, { actorId: user.id, action: 'auth.passkey_remove', targetType: 'passkey', targetId: id, ...meta });
}
