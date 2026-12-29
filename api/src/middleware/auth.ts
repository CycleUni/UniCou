/**
 * Authentication (SDD §6.2 #3, §6.6):
 *  - `Authorization: Bearer` present → only Bearer is used, cookies are ignored entirely.
 *  - otherwise `__Host-uc_at` cookie; neither → anonymous.
 *  - Every authenticated request re-reads role / is_active / is_banned / token_version and the refresh family's
 *    revocation in one query, so bans, demotions, sign-out and "log out everywhere" take effect immediately.
 *    D1 failure → 503 (never a spurious 401).
 *  - An exam-only session (docs/05-seb-api.md §4.2) gets 403 auth.errExamSessionScope outside its exam's calls.
 *  - A request made for an AI tool (docs/11-mcp-server.md §3) gets 403 common.errForbidden outside its scopes' calls.
 *  - Until the current POLICY.TERMS_VERSION is accepted (migration 0001), 403 auth.errTermsRequired except on
 *    routes that pass `pendingTerms` (GET /me, POST /me/terms, DELETE /me, sign-out, re-auth).
 */
import type { Context, MiddlewareHandler } from 'hono';
import type { Database } from '../db';
import type { Read } from '../db/read';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { JwtError, verifyJwt } from '../lib/jwt';
import type { UiLocale } from '../lib/localeText';
import { POLICY } from '../lib/policy';
import { mcpEnabled, mcpOfClaim, mcpPathOf, mcpQueryAllowed, mcpScopeAllows, type McpAccess } from '../mcp/scope';
import { cookieValues } from '../lib/cookies';
import { COOKIE_ACCESS } from '../lib/session';
import { nowSeconds } from '../lib/time';
import { type AdminScope, type GlobalRole, loadAuthSession } from '../services/accounts/users';
import { recordActivity } from '../services/admin/activity';
import { examOfClaim, examScopeAllows, examScopeOpenBook, type ExamClaim, type ExamScope } from '../services/seb/examScope';
import { loadSettings } from '../services/seb/settings';
import { firstReadOf } from './firstRead';

export interface AccessExtra {
  /** Epoch seconds of the interactive sign-in that started this session (requireRecentSignIn). */
  auth_time: number;
  /** Refresh family id (logout / logout-all). */
  fam: string;
  /** users.token_version at issue time. */
  tv: number;
  /** An exam-only session (Safe Exam Browser sign-in): the exam, its course and the end. */
  exam?: ExamClaim;
  /** Minted by the MCP gateway for one call: the scopes that apply. */
  mcp?: McpAccess;
}

export interface AuthContext {
  userId: string;
  role: GlobalRole;
  adminScope: AdminScope;
  schoolId: string | null;
  authTime: number;
  family: string;
  /** users.token_version this request was authenticated against (WS tickets carry it). */
  tokenVersion: number;
  /** The account language preference (users.locale), from the same per-request user re-read. */
  locale: UiLocale;
  /** Home socket presence expiry (users.home_live_until), from the same per-request re-read. */
  homeLiveUntil: number | null;
  via: 'bearer' | 'cookie';
  /** Set for an exam-only session: everything but that exam's calls answers 403 auth.errExamSessionScope. */
  exam: ExamScope | null;
  /** Set for a request made for an AI tool: only the calls of its scopes, and in a course only those of the role held there. */
  mcp: McpAccess | null;
  /** The current terms are accepted; false only on routes that let such an account through (`pendingTerms`). */
  termsAccepted: boolean;
}

function extractToken(c: Context<AppEnv>): { token: string; via: AuthContext['via'] } | null {
  const authz = c.req.header('Authorization');
  if (authz !== undefined) {
    const m = /^Bearer\s+(\S+)$/i.exec(authz);
    if (!m?.[1]) throw new AppError('common.errUnauthorized');
    return { token: m[1], via: 'bearer' };
  }
  const values = cookieValues(c.req.header('Cookie'), COOKIE_ACCESS);
  if (values.length === 0) return null;
  if (values.length > 1 || !values[0]) throw new AppError('common.errUnauthorized');
  return { token: values[0], via: 'cookie' };
}

/** The access token the request presents (same precedence as authentication), unjudged; null when none or malformed. */
export function presentedAccessToken(c: Context<AppEnv>): string | null {
  try {
    return extractToken(c)?.token ?? null;
  } catch {
    return null;
  }
}

export interface AuthOptions {
  /**
   * Let a user who has not accepted the current terms through (GET /me, POST /me/terms, DELETE /me, sign-out,
   * re-auth): everything else answers 403 auth.errTermsRequired until they do.
   */
  pendingTerms?: boolean;
  /** The route's own first read, sent in the sign-in check's statement: use `signedInWith`. */
  own?: RouteRead;
}

/** What a route reads with the sign-in check ([family]: the session's refresh family); undefined: nothing for this request. */
type RouteRead<T = unknown> = (db: Database, userId: string, c: Context<AppEnv>, family: string) => Read<T> | undefined;

async function authenticate(c: Context<AppEnv>, opts: AuthOptions = {}): Promise<AuthContext | null> {
  // Checked once per request: a guard in front of the route (middleware/sebGate.ts) may have asked already.
  const checked = c.get('auth');
  if (checked !== undefined) {
    if (!checked.termsAccepted && opts.pendingTerms !== true) throw new AppError('auth.errTermsRequired');
    return checked;
  }
  const found = extractToken(c);
  if (found === null) return null;
  let claims;
  try {
    claims = await verifyJwt<AccessExtra>(c.env.SECRET_KEY, 'access', found.token);
  } catch (e) {
    if (e instanceof JwtError && e.reason === 'expired') throw new AppError('auth.errTokenExpired');
    if (e instanceof JwtError) throw new AppError('common.errUnauthorized');
    throw e;
  }
  // One query: the user row, whether this device's refresh family was revoked, and what the path's guards need.
  const { own } = opts;
  const session = await loadAuthSession(
    c.env,
    claims.sub,
    claims.mcp !== undefined ? null : claims.fam,
    firstReadOf(c.req.method, c.req.path),
    own && ((db, userId) => own(db, userId, c, claims.fam)),
  );
  if (session === null) throw new AppError('common.errUnauthorized');
  const { user } = session;
  if (user.tokenVersion !== claims.tv) throw new AppError('auth.errSessionRevoked');
  // Sign-out of this device (revoked refresh family) must end its access token too, not just after ACCESS_TTL.
  if (session.familyRevoked) throw new AppError('auth.errSessionRevoked');
  if (user.isBanned || !user.isActive) throw new AppError('auth.errAccountDisabled');
  const exam = claims.exam === undefined ? null : examOfClaim(claims.exam);
  if (exam !== null) {
    const path = c.req.path.replace(/^\/api\/v1(?=\/)/, '');
    const allowed =
      examScopeAllows(exam, c.req.method, path) ||
      (examScopeOpenBook(exam, c.req.method, path) && (await loadSettings(c.env, exam.activityId))?.options.open_book === true);
    if (!allowed) throw new AppError('auth.errExamSessionScope');
  }
  let mcp: McpAccess | null = null;
  if (claims.mcp !== undefined) {
    mcp = mcpOfClaim(claims.mcp);
    const path = mcpPathOf(c.req.path);
    if (mcp === null || !mcpEnabled(c.env) || !mcpScopeAllows(mcp.scopes, c.req.method, path) || !mcpQueryAllowed(c.req.query())) {
      throw new AppError('common.errForbidden');
    }
  }
  if (!user.termsAccepted && opts.pendingTerms !== true) throw new AppError('auth.errTermsRequired');
  const ctx: AuthContext = {
    userId: user.id,
    role: user.role,
    adminScope: user.adminScope,
    schoolId: user.schoolId,
    authTime: claims.auth_time,
    family: claims.fam,
    tokenVersion: user.tokenVersion,
    locale: user.locale,
    homeLiveUntil: user.homeLiveUntil,
    via: found.via,
    exam,
    mcp,
    termsAccepted: user.termsAccepted,
  };
  if (session.first !== null) c.set('first', session.first);
  if (session.own !== undefined) c.set('own', session.own);
  c.set('userId', ctx.userId);
  c.set('auth', ctx);
  // Active-user analytics (UniBooks' ACTIVITY_EVENTS): throttled, best effort, never fails the request.
  recordActivity(c.env, c.req.path, { id: ctx.userId, role: ctx.role, schoolId: ctx.schoolId });
  return ctx;
}

/** Populate c.var.auth when credentials are present; anonymous otherwise. Invalid credentials still fail. */
export const optionalAuth = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  await authenticate(c);
  await next();
};

export const requireAuth =
  (opts: AuthOptions = {}): MiddlewareHandler<AppEnv> =>
  async (c, next) => {
    if ((await authenticate(c, opts)) === null) throw new AppError('common.errUnauthorized');
    await next();
  };

/**
 * requireAuth plus a read of the signed-in user in the same statement: `guard` is the middleware, `of(c)` the answer
 * (made only once the sign-in was accepted; the course role is the caller's to check first). For routes that would otherwise read right after signing in.
 */
export function signedInWith<T>(own: RouteRead<T>, opts: AuthOptions = {}) {
  return {
    guard: requireAuth({ ...opts, own }),
    of: (c: Context<AppEnv>): T => {
      const made = c.get('own');
      if (made === undefined) throw new AppError('common.errUnauthorized');
      return made() as T;
    },
  };
}

export function getAuth(c: Context<AppEnv>): AuthContext {
  const a = c.get('auth');
  if (a === undefined) throw new AppError('common.errUnauthorized');
  return a;
}

export const requireGlobalRole =
  (...roles: GlobalRole[]): MiddlewareHandler<AppEnv> =>
  async (c, next) => {
    if (!roles.includes(getAuth(c).role)) throw new AppError('common.errForbidden');
    await next();
  };

/** Site owner / ops only (admin_scope 'super' or 'platform'); school staff are admins too but get 403 here. */
export const requirePlatformAdmin = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const a = getAuth(c);
  if (a.role !== 'admin' || a.adminScope === 'school') throw new AppError('common.errForbidden');
  await next();
};

/** The super admin only (admin_scope = 'super'): platform settings and who may be a platform admin. */
export const requireSuperAdmin = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const a = getAuth(c);
  if (a.role !== 'admin' || a.adminScope !== 'super') throw new AppError('common.errForbidden');
  await next();
};

/** auth_time within RECENT_SIGNIN_WINDOW (delete course, change password, logout-all, admin edits). */
export const requireRecentSignIn = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  if (nowSeconds() - getAuth(c).authTime > POLICY.RECENT_SIGNIN_WINDOW / 1000) throw new AppError('auth.errRecentSignInRequired');
  await next();
};
