/** Opening, checking and renewing an MCP connection (docs/11-mcp-server.md §2). */
import { and, eq, isNull } from 'drizzle-orm';
import { courseMembers, courses, createDb } from '../db';
import type { Env } from '../env';
import { uuidv7 } from '../lib/ids';
import { log } from '../lib/log';
import { POLICY } from '../lib/policy';
import { now, nowSeconds } from '../lib/time';
import type { UniAuthExchange } from '../lib/uniauth';
import { audit } from '../services/admin/audit';
import { assertUsable, redeemUniauthCode } from '../services/accounts/auth';
import { adminTwoStepRequired, recordSecondFactor } from '../services/accounts/passkeys';
import { applySessionCheck } from '../services/accounts/sessions';
import { checkUniauthSession } from '../services/accounts/uniauthSession';
import { findUserById, loadAuthUser, type AuthUser, type UserRow } from '../services/accounts/users';
import {
  hasAdminScope,
  kindOfScope,
  MCP_ADMIN_GRANT_TTL,
  MCP_GRANT_TTL,
  type McpConnection,
  type McpErrorCode,
  type McpIdentity,
  type McpKind,
  type McpOpenInput,
  type McpResult,
  type McpScope,
  type McpSignInInput,
} from './contract';
import { readIdentity, signIdentity, signTicket, type Ticket, type TicketExtra } from './ticket';

const no = (code: McpErrorCode) => ({ ok: false as const, code });

async function connection(env: Env, user: UserRow, t: TicketExtra, exp: number): Promise<McpResult<McpConnection>> {
  const ticket = await signTicket(env, user.id, t, exp);
  return { ok: true, data: { ticket, userId: user.id, displayName: user.display_name, locale: user.locale, expiresAt: exp } };
}

/**
 * The roles an account has now, so what it may approve. What they may do in a course is judged per course and per request
 * (requireCourseRole). Never empty: whoever is nothing else is a student, perhaps one without courses yet.
 */
async function kindsOf(env: Env, user: UserRow): Promise<McpKind[]> {
  const held = await createDb(env.UNICOU_DB)
    .selectDistinct({ role: courseMembers.courseRole })
    .from(courseMembers)
    .innerJoin(courses, eq(courses.id, courseMembers.courseId))
    .where(and(eq(courseMembers.userId, user.id), eq(courseMembers.status, 'active'), isNull(courses.deletedAt)));
  const roles = held.map((r) => r.role);
  const admin = user.role === 'admin' && (user.admin_scope !== 'school' || user.school_id !== null);
  const teacher = user.role === 'teacher' || roles.includes('owner') || roles.includes('ta');
  const staffAccount = user.role === 'teacher' || user.role === 'admin';
  const student = roles.includes('student') || !staffAccount || !(teacher || admin);
  return ['me', ...(student ? ['student' as const] : []), ...(teacher ? ['teacher' as const] : []), ...(admin ? ['admin' as const] : [])];
}

/**
 * When the CycleUni sign-in used a passkey (ms); undefined without one. Stricter than the console, which also takes Google, Apple
 * and school sign-ins (startUniauthSession): an administrator's connection is opened with a passkey only. UniAuth gives the
 * session's sign-in time, never later than the passkey, so this can only lapse early, never late.
 */
const passkeyTime = (ctx: UniAuthExchange['ctx']): number | undefined =>
  ctx?.passkeyAt ?? (ctx?.amr.includes('passkey') ? ctx.authTime : undefined);

/** Who the code belongs to. Opens nothing. Throws the AppErrors of a CycleUni sign-in. */
export async function signInForConsent(env: Env, input: McpSignInInput): Promise<McpResult<McpIdentity>> {
  const { res, user: signedIn } = await redeemUniauthCode(env, input);
  // Read again: the sign-in may just have recorded that the terms are accepted.
  const user = (await findUserById(env, signedIn.id)) ?? signedIn;
  assertUsable(user);
  if (user.terms_accepted_at === null) return no('terms_required');
  const pk = passkeyTime(res.ctx);
  const identity = await signIdentity(env, user.id, {
    tv: user.token_version,
    // UniAuth's times are milliseconds.
    at: res.ctx === undefined ? nowSeconds() : Math.floor(res.ctx.authTime / 1000),
    ua: { authTokenVersion: res.user.tokenVersion, authCheckedAt: now() },
    ...(pk === undefined ? {} : { pk }),
  });
  return {
    ok: true,
    data: { identity, userId: user.id, displayName: user.display_name, locale: user.locale, kinds: await kindsOf(env, user) },
  };
}

/** [scopes] are already known to be ours. */
export async function openConnection(
  env: Env,
  input: Omit<McpOpenInput, 'scopes'> & { scopes: McpScope[] },
): Promise<McpResult<McpConnection>> {
  const { scopes } = input;
  const who = await readIdentity(env, input.identity);
  if (who === null) return no('invalid_code');
  // Minutes may have passed since the sign-in: everything is judged as of now.
  const user = await findUserById(env, who.sub);
  if (user === null) return no('account_disabled');
  assertUsable(user);
  if (user.token_version !== who.tv) return no('invalid_code');
  if (user.terms_accepted_at === null) return no('terms_required');
  const kinds = await kindsOf(env, user);
  if (!scopes.every((scope) => kinds.includes(kindOfScope(scope)))) return no('role_not_allowed');

  const started = nowSeconds();
  let exp = started + MCP_GRANT_TTL;
  const gid = uuidv7();
  if (hasAdminScope(scopes)) {
    exp = started + MCP_ADMIN_GRANT_TTL;
    if (adminTwoStepRequired(env)) {
      if (who.pk === undefined || now() - who.pk > POLICY.SECOND_FACTOR_TTL) return no('passkey_required');
      // The admin API stops accepting the passkey then (requireSecondFactor), so the connection says so from the start.
      exp = Math.min(exp, Math.floor((who.pk + POLICY.SECOND_FACTOR_TTL) / 1000));
    }
    if (who.pk !== undefined) await recordSecondFactor(env, { userId: user.id, familyId: gid }, { at: who.pk, method: 'sign_in' });
  }
  await audit(env, {
    actorId: user.id,
    action: 'auth.mcp_connect',
    targetType: 'mcp_grant',
    targetId: gid,
    details: { scopes, client: input.clientName },
    ...(input.clientIp === undefined ? {} : { ip: input.clientIp }),
    ua: 'UniCou-MCP',
  });
  return connection(env, user, { gid, scopes, tv: user.token_version, at: who.at, st: started, ua: who.ua }, exp);
}

/** Why the account can no longer use the connection; null when it can. */
function refusal(user: AuthUser | null, t: Ticket): McpErrorCode | null {
  if (user === null || user.isBanned || !user.isActive) return 'account_disabled';
  if (user.tokenVersion !== t.tv) return 'revoked';
  return hasAdminScope(t.scopes) && user.role !== 'admin' ? 'role_not_allowed' : null;
}

export async function checkConnection(env: Env, t: Ticket): Promise<McpResult<{ userId: string }>> {
  const refused = refusal(await loadAuthUser(env, t.sub), t);
  return refused === null ? { ok: true, data: { userId: t.sub } } : no(refused);
}

/** Ask UniAuth again, as a refresh rotation does (a password change there ends the connection), and start the unused time anew. */
export async function renewConnection(env: Env, t: Ticket): Promise<McpResult<McpConnection>> {
  if (hasAdminScope(t.scopes)) return no('revoked');
  const refused = refusal(await loadAuthUser(env, t.sub), t);
  if (refused !== null) return no(refused);
  const verdict = await checkUniauthSession(env, t.sub, t.ua, t.st * 1000);
  if (verdict.kind === 'stale') return no('unavailable');
  if (verdict.kind === 'revoke') {
    log('info', { msg: 'mcp.renew_refused', user_id: t.sub, reason: verdict.reason });
    return no(verdict.reason === 'locked' || verdict.reason === 'deleted' ? 'account_disabled' : 'revoked');
  }
  let user = await findUserById(env, t.sub);
  if (user === null) return no('account_disabled');
  if (await applySessionCheck(env, user, verdict.check)) user = (await findUserById(env, t.sub)) ?? user;
  const { gid, scopes, tv, at, st } = t;
  return connection(env, user, { gid, scopes, tv, at, st, ua: verdict.stamp }, nowSeconds() + MCP_GRANT_TTL);
}
