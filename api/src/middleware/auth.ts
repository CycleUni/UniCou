/**
 * Authentication (SDD §6.2 #3, §6.6):
 *  - `Authorization: Bearer` present → only Bearer is used, cookies are ignored entirely.
 *  - otherwise `__Host-uc_at` cookie; neither → anonymous.
 *  - Every authenticated request re-reads role / is_active / is_banned / token_version from D1, so bans,
 *    demotions and "log out everywhere" take effect immediately. D1 failure → 503 (never a spurious 401).
 *  - AUTH_BACKEND=uniauth + UA_STANDING=mirror: also UniAuth's standing mirror (standing.ts): platform restrictions deny with the
 *    local ones, admin power = UniAuth staff roles, and no UniAuth RPC on the request path in the steady state.
 *  - Until the current POLICY.TERMS_VERSION is accepted (migration 0001), 403 auth.errTermsRequired except on
 *    routes that pass `pendingTerms` (GET /me, POST /me/terms, DELETE /me, sign-out, re-auth).
 */
import type { Context, MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { JwtError, verifyJwt } from '../lib/jwt';
import { POLICY } from '../lib/policy';
import { COOKIE_ACCESS, cookieValues } from '../lib/session';
import { nowSeconds } from '../lib/time';
import { standingGate } from '../services/accounts/standing';
import { type AdminScope, loadAuthUser, type GlobalRole } from '../services/accounts/users';
import { recordActivity } from '../services/admin/activity';

export interface AccessExtra {
  /** Epoch seconds of the interactive sign-in that started this session (requireRecentSignIn). */
  auth_time: number;
  /** Refresh family id (logout / logout-all). */
  fam: string;
  /** users.token_version at issue time. */
  tv: number;
}

export interface AuthContext {
  userId: string;
  role: GlobalRole;
  adminScope: AdminScope;
  schoolId: string | null;
  authTime: number;
  family: string;
  via: 'bearer' | 'cookie';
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
}

async function authenticate(c: Context<AppEnv>, opts: AuthOptions = {}): Promise<AuthContext | null> {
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
  const loaded = await loadAuthUser(c.env, claims.sub);
  if (loaded === null) throw new AppError('common.errUnauthorized');
  if (loaded.tokenVersion !== claims.tv) throw new AppError('auth.errSessionRevoked');
  if (loaded.isBanned || !loaded.isActive) throw new AppError('auth.errAccountDisabled');
  // UniAuth's standing (AUTH_BACKEND=uniauth, UA_STANDING=mirror): a platform restriction holds with the local ones, and admin power
  // comes from UniAuth's staff roles. Reads the mirror loadAuthUser fetched: no UniAuth call unless it is missing or 30 minutes old.
  const user = await standingGate(c.env, loaded, opts);
  if (!user.termsAccepted && opts.pendingTerms !== true) throw new AppError('auth.errTermsRequired');
  const ctx: AuthContext = {
    userId: user.id,
    role: user.role,
    adminScope: user.adminScope,
    schoolId: user.schoolId,
    authTime: claims.auth_time,
    family: claims.fam,
    via: found.via,
  };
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

/** Site owner / ops only (admin_scope = 'platform'); school staff are admins too but get 403 here. */
export const requirePlatformAdmin = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const a = getAuth(c);
  if (a.role !== 'admin' || a.adminScope !== 'platform') throw new AppError('common.errForbidden');
  await next();
};

/** auth_time within RECENT_SIGNIN_WINDOW (delete course, change password, logout-all, admin edits). */
export const requireRecentSignIn = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  if (nowSeconds() - getAuth(c).authTime > POLICY.RECENT_SIGNIN_WINDOW / 1000) throw new AppError('auth.errRecentSignInRequired');
  await next();
};
