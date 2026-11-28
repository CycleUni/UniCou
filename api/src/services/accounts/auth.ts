/**
 * Account flows (SDD §6, §9.2 AUTH): register, verify e-mail, login, activation, password change.
 * Anti-enumeration (SDD §7 #8): unknown, unactivated and wrong-password logins look identical;
 * register and activation-resend never reveal whether the e-mail exists.
 */
import { eq, sql } from 'drizzle-orm';
import { createDb, users } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { hitLimit, outcomeGuard } from '../../middleware/rateLimit';
import { audit, auditInsert, type RequestMeta } from '../admin/audit';
import { isUniqueViolation } from '../roster/members';
import { enqueueEmail } from '../notify/enqueue';
import { consumeOneTimeToken } from './oneTimeTokens';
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
  input: { email: string; password: string; client: ClientKind; deviceLabel?: string | undefined },
  meta: RequestMeta,
): Promise<SessionResult> {
  const email = normaliseEmail(input.email);
  const guard = outcomeGuard(env, 'login-fail', POLICY.LOGIN_FAIL_LIMIT, email);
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

// ── activation (D-13) ───────────────────────────────────
export async function activate(
  env: Env,
  input: { token: string; password: string; client: ClientKind; deviceLabel?: string | undefined },
): Promise<SessionResult> {
  const userId = await consumeOneTimeToken(env, input.token, 'activate');
  if (userId === null) throw new AppError('auth.errInvalidToken');
  const { hash, params } = await hashPassword(input.password);
  const t = now();
  await createDb(env.UNICOU_DB)
    .update(users)
    .set({
      passwordHash: hash,
      passwordParams: params,
      activatedAt: sql`COALESCE(${users.activatedAt}, ${t})`,
      emailVerifiedAt: sql`COALESCE(${users.emailVerifiedAt}, ${t})`,
      updatedAt: t,
    })
    .where(eq(users.id, userId));
  const user = await findUserById(env, userId);
  if (user === null) throw new AppError('auth.errInvalidToken');
  assertUsable(user);
  const session = await issueSession(env, user.id, user.token_version, input.client, { deviceLabel: input.deviceLabel ?? null });
  return { session, user };
}

export async function resendActivation(env: Env, emailRaw: string): Promise<void> {
  const email = normaliseEmail(emailRaw);
  await hitLimit(env, 'mail-send', POLICY.MAIL_SEND_LIMIT, email);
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
  if (!(await verifyPassword(input.current, user.password_hash, user.password_params))) {
    await guard.fail();
    throw new AppError('auth.errInvalidCredentials');
  }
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
 * for the user: a link to set a password). Limited per e-mail (MAIL_SEND_LIMIT, shared with resend).
 */
export async function forgotPassword(env: Env, emailRaw: string): Promise<void> {
  const email = normaliseEmail(emailRaw);
  await hitLimit(env, 'mail-send', POLICY.MAIL_SEND_LIMIT, email);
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
  const userId = await consumeOneTimeToken(env, input.token, 'reset_password');
  if (userId === null) throw new AppError('auth.errInvalidToken');
  const { hash, params } = await hashPassword(input.password);
  const t = now();
  const db = createDb(env.UNICOU_DB);
  await db.batch([
    db
      .update(users)
      .set({ passwordHash: hash, passwordParams: params, emailVerifiedAt: sql`COALESCE(${users.emailVerifiedAt}, ${t})`, updatedAt: t })
      .where(eq(users.id, userId)),
    ...revokeAllForUser(db, userId),
    auditInsert(db, { actorId: userId, action: 'auth.password_reset', targetType: 'user', targetId: userId, ...meta }),
  ]);
}
