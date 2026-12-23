/** Opening, checking and renewing an MCP connection (docs/11-mcp-server.md §2). */
import { and, eq, inArray, isNull } from 'drizzle-orm';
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
  MCP_GRANT_TTL,
  type McpConnection,
  type McpErrorCode,
  type McpKind,
  type McpRedeemInput,
  type McpResult,
  type McpScope,
} from './contract';
import { signTicket, type Ticket, type TicketExtra } from './ticket';

const no = (code: McpErrorCode) => ({ ok: false as const, code });

async function connection(env: Env, user: UserRow, t: TicketExtra, exp: number): Promise<McpResult<McpConnection>> {
  const ticket = await signTicket(env, user.id, t, exp);
  return { ok: true, data: { ticket, userId: user.id, displayName: user.display_name, locale: user.locale, expiresAt: exp } };
}

/** Owner or TA of at least one course that still exists. */
async function teachesACourse(env: Env, userId: string): Promise<boolean> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ id: courses.id })
    .from(courseMembers)
    .innerJoin(courses, eq(courses.id, courseMembers.courseId))
    .where(
      and(
        eq(courseMembers.userId, userId),
        eq(courseMembers.status, 'active'),
        inArray(courseMembers.courseRole, ['owner', 'ta']),
        isNull(courses.deletedAt),
      ),
    )
    .limit(1);
  return row !== undefined;
}

/** Who may open which server. What they may do in a course is judged per course (requireCourseRole). */
async function mayConnect(env: Env, kind: McpKind, user: UserRow): Promise<boolean> {
  if (kind === 'student') return true;
  if (kind === 'teacher') return user.role === 'teacher' || user.role === 'admin' || (await teachesACourse(env, user.id));
  return user.role === 'admin' && (user.admin_scope !== 'school' || user.school_id !== null);
}

/**
 * When the CycleUni sign-in used a passkey (ms); undefined without one. Stricter than the console, which also takes Google, Apple
 * and school sign-ins (startUniauthSession): an administrator's connection is opened with a passkey only. UniAuth gives the
 * session's sign-in time, never later than the passkey, so this can only lapse early, never late.
 */
const passkeyTime = (ctx: UniAuthExchange['ctx']): number | undefined =>
  ctx?.passkeyAt ?? (ctx?.amr.includes('passkey') ? ctx.authTime : undefined);

/** [scopes] are already known to be this server's. Throws the AppErrors of a CycleUni sign-in. */
export async function openConnection(
  env: Env,
  input: Omit<McpRedeemInput, 'scopes'> & { scopes: McpScope[] },
): Promise<McpResult<McpConnection>> {
  const { kind, scopes } = input;
  const { res, user: signedIn } = await redeemUniauthCode(env, input);
  // Read again: the sign-in may just have recorded that the terms are accepted.
  const user = (await findUserById(env, signedIn.id)) ?? signedIn;
  assertUsable(user);
  if (user.terms_accepted_at === null) return no('terms_required');
  if (!(await mayConnect(env, kind, user))) return no('role_not_allowed');

  const started = nowSeconds();
  let exp = started + MCP_GRANT_TTL[kind];
  const gid = uuidv7();
  if (kind === 'admin') {
    const passkeyAt = passkeyTime(res.ctx);
    if (adminTwoStepRequired(env)) {
      if (passkeyAt === undefined || now() - passkeyAt > POLICY.SECOND_FACTOR_TTL) return no('passkey_required');
      // The admin API stops accepting the passkey then (requireSecondFactor), so the connection says so from the start.
      exp = Math.min(exp, Math.floor((passkeyAt + POLICY.SECOND_FACTOR_TTL) / 1000));
    }
    if (passkeyAt !== undefined) await recordSecondFactor(env, { userId: user.id, familyId: gid }, { at: passkeyAt, method: 'sign_in' });
  }
  await audit(env, {
    actorId: user.id,
    action: 'auth.mcp_connect',
    targetType: 'mcp_grant',
    targetId: gid,
    details: { kind, scopes, client: input.clientName },
    ...(input.clientIp === undefined ? {} : { ip: input.clientIp }),
    ua: `UniCou-MCP/${kind}`,
  });
  return connection(
    env,
    user,
    {
      kind,
      gid,
      scopes,
      tv: user.token_version,
      // UniAuth's times are milliseconds.
      at: res.ctx === undefined ? started : Math.floor(res.ctx.authTime / 1000),
      st: started,
      ua: { authTokenVersion: res.user.tokenVersion, authCheckedAt: now() },
    },
    exp,
  );
}

/** Why the account can no longer use the connection; null when it can. */
function refusal(user: AuthUser | null, t: Ticket): McpErrorCode | null {
  if (user === null || user.isBanned || !user.isActive) return 'account_disabled';
  if (user.tokenVersion !== t.tv) return 'revoked';
  return t.kind === 'admin' && user.role !== 'admin' ? 'role_not_allowed' : null;
}

export async function checkConnection(env: Env, t: Ticket): Promise<McpResult<{ userId: string }>> {
  const refused = refusal(await loadAuthUser(env, t.sub), t);
  return refused === null ? { ok: true, data: { userId: t.sub } } : no(refused);
}

/** Ask UniAuth again, as a refresh rotation does (a password change there ends the connection). */
export async function renewConnection(env: Env, t: Ticket): Promise<McpResult<McpConnection>> {
  if (t.kind === 'admin') return no('revoked');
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
  const { kind, gid, scopes, tv, at, st } = t;
  return connection(env, user, { kind, gid, scopes, tv, at, st, ua: verdict.stamp }, t.exp);
}
