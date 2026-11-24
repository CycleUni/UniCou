/**
 * Sessions: access + rotating refresh tokens (SDD §6.2, §6.5).
 *  - Each refresh JWT maps to one refresh_tokens row (jti); rows chain by family_id.
 *  - Rotation is a conditional INSERT…SELECT + UPDATE in one batch; only one concurrent rotation wins.
 *  - Within REFRESH_REPLAY_GRACE a replay of the just-rotated token returns the successor again
 *    (deterministic re-sign of the successor row); beyond it the whole family is revoked.
 *  - Families are bound to their channel: `web` only via cookie, `native`/`web_bearer` only via body.
 *  - D1 failure → 503, never 401 (do not log users out because of our outage).
 */
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { JwtError, signJwt, verifyJwt } from '../../lib/jwt';
import { POLICY } from '../../lib/policy';
import { now, nowSeconds } from '../../lib/time';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { loadAuthUser } from './users';

export type ClientKind = 'web' | 'native' | 'web_bearer';
export type RefreshChannel = 'cookie' | 'body';

export interface RefreshExtra {
  fam: string;
  ck: ClientKind;
  /** Family start (epoch s) — caps web_bearer families at REFRESH_TTL_WEB_BEARER. */
  fst: number;
  /** auth_time of the original interactive sign-in. */
  at: number;
}

export interface IssuedSession {
  userId: string;
  accessToken: string;
  refreshToken: string;
  /** Epoch seconds. */
  accessExp: number;
  refreshExp: number;
  familyId: string;
  clientKind: ClientKind;
  issuedAt: number;
}

interface RefreshRow {
  jti: string;
  user_id: string;
  family_id: string;
  client_kind: ClientKind;
  device_label: string | null;
  issued_at: number;
  expires_at: number;
  rotated_at: number | null;
  replaced_by: string | null;
  revoked_at: number | null;
}

const ACCESS_TTL_S = POLICY.ACCESS_TTL / 1000;

function familyCapSeconds(ck: ClientKind, fst: number): number {
  return ck === 'web_bearer' ? fst + POLICY.REFRESH_TTL_WEB_BEARER / 1000 : Number.POSITIVE_INFINITY;
}

async function d1<T>(fn: () => Promise<T>): Promise<T> {
  try {
    return await fn();
  } catch (e) {
    throw new AppError('common.errUnavailable', { cause: e });
  }
}

async function signAccess(
  env: Env,
  userId: string,
  tv: number,
  authTime: number,
  fam: string,
  iat: number,
): Promise<{ token: string; exp: number }> {
  const exp = iat + ACCESS_TTL_S;
  return { token: await signJwt(env.SECRET_KEY, 'access', userId, { auth_time: authTime, fam, tv }, { iat, exp }), exp };
}

function signRefreshForRow(
  env: Env,
  row: Pick<RefreshRow, 'jti' | 'user_id' | 'issued_at' | 'expires_at'>,
  extra: RefreshExtra,
): Promise<string> {
  // Deterministic: the same row always yields the same token string (grace replay returns it again).
  return signJwt(env.SECRET_KEY, 'refresh', row.user_id, extra, {
    jti: row.jti,
    iat: Math.floor(row.issued_at / 1000),
    exp: Math.floor(row.expires_at / 1000),
  });
}

/** New family after an interactive sign-in (login, activation, password change). */
export async function issueSession(
  env: Env,
  userId: string,
  tokenVersion: number,
  clientKind: ClientKind,
  opts: { deviceLabel?: string | null; authTime?: number } = {},
): Promise<IssuedSession> {
  const iat = nowSeconds();
  const familyId = uuidv7();
  const authTime = opts.authTime ?? iat;
  const exp = Math.min(iat + POLICY.REFRESH_TTL / 1000, familyCapSeconds(clientKind, iat));
  const row = { jti: uuidv7(), user_id: userId, issued_at: iat * 1000, expires_at: exp * 1000 };
  await d1(() =>
    env.DB.prepare(
      `INSERT INTO refresh_tokens (jti, user_id, family_id, client_kind, device_label, issued_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?)`,
    )
      .bind(row.jti, userId, familyId, clientKind, opts.deviceLabel?.slice(0, 60) ?? null, row.issued_at, row.expires_at)
      .run(),
  );
  const access = await signAccess(env, userId, tokenVersion, authTime, familyId, iat);
  const refreshToken = await signRefreshForRow(env, row, { fam: familyId, ck: clientKind, fst: iat, at: authTime });
  return { userId, accessToken: access.token, refreshToken, accessExp: access.exp, refreshExp: exp, familyId, clientKind, issuedAt: iat };
}

export function revokeFamilyStmt(env: Env, familyId: string): D1PreparedStatement {
  return env.DB.prepare(`UPDATE refresh_tokens SET revoked_at = ? WHERE family_id = ? AND revoked_at IS NULL`).bind(now(), familyId);
}

export async function revokeFamily(env: Env, familyId: string): Promise<void> {
  await d1(() => revokeFamilyStmt(env, familyId).run());
}

export function revokeAllForUserStmts(env: Env, userId: string): D1PreparedStatement[] {
  return [
    env.DB.prepare(`UPDATE users SET token_version = token_version + 1, updated_at = ? WHERE id = ?`).bind(now(), userId),
    env.DB.prepare(`UPDATE refresh_tokens SET revoked_at = ? WHERE user_id = ? AND revoked_at IS NULL`).bind(now(), userId),
  ];
}

export async function familyClientKind(env: Env, familyId: string): Promise<ClientKind | null> {
  const row = await d1(() =>
    env.DB.prepare(`SELECT client_kind FROM refresh_tokens WHERE family_id = ? LIMIT 1`)
      .bind(familyId)
      .first<{ client_kind: ClientKind }>(),
  );
  return row?.client_kind ?? null;
}

export interface RefreshInput {
  token: string;
  channel: RefreshChannel;
  /** Origin header is an allowed origin (required for web_bearer families). */
  originAllowed: boolean;
  meta: RequestMeta;
}

const revoked = () => new AppError('auth.errSessionRevoked');

export async function rotateRefresh(env: Env, input: RefreshInput, depth = 0): Promise<IssuedSession> {
  let claims;
  try {
    claims = await verifyJwt<RefreshExtra>(env.SECRET_KEY, 'refresh', input.token);
  } catch (e) {
    if (e instanceof JwtError) throw e.reason === 'expired' ? new AppError('auth.errSessionExpired') : revoked();
    throw e;
  }
  const row = await d1(() => env.DB.prepare(`SELECT * FROM refresh_tokens WHERE jti = ?`).bind(claims.jti).first<RefreshRow>());
  if (row === null || row.user_id !== claims.sub || row.family_id !== claims.fam) throw revoked();
  if (row.revoked_at !== null) throw revoked();

  const expected: RefreshChannel = row.client_kind === 'web' ? 'cookie' : 'body';
  if (input.channel !== expected) {
    await d1(() =>
      env.DB.batch([
        revokeFamilyStmt(env, row.family_id),
        auditStmt(env, {
          actorId: row.user_id,
          action: 'auth.refresh_channel_mismatch',
          targetType: 'refresh_family',
          targetId: row.family_id,
          ...input.meta,
        }),
      ]),
    );
    throw revoked();
  }
  if (row.client_kind === 'web_bearer' && !input.originAllowed) throw new AppError('auth.errClientMismatch');

  const user = await loadAuthUser(env, row.user_id);
  if (user === null) throw revoked();
  if (user.isBanned || !user.isActive) throw new AppError('auth.errAccountDisabled');

  const t = now();
  const extraBase = { fam: row.family_id, ck: row.client_kind, fst: claims.fst, at: claims.at };

  if (row.rotated_at !== null) {
    if (t - row.rotated_at <= POLICY.REFRESH_REPLAY_GRACE && row.replaced_by !== null) {
      const succ = await d1(() => env.DB.prepare(`SELECT * FROM refresh_tokens WHERE jti = ?`).bind(row.replaced_by).first<RefreshRow>());
      if (succ !== null && succ.revoked_at === null) {
        const iat = nowSeconds();
        const access = await signAccess(env, user.id, user.tokenVersion, claims.at, row.family_id, iat);
        return {
          userId: user.id,
          accessToken: access.token,
          refreshToken: await signRefreshForRow(env, succ, extraBase),
          accessExp: access.exp,
          refreshExp: Math.floor(succ.expires_at / 1000),
          familyId: row.family_id,
          clientKind: row.client_kind,
          issuedAt: iat,
        };
      }
    }
    await d1(() =>
      env.DB.batch([
        revokeFamilyStmt(env, row.family_id),
        auditStmt(env, {
          actorId: row.user_id,
          action: 'auth.refresh_replay',
          targetType: 'refresh_family',
          targetId: row.family_id,
          ...input.meta,
        }),
      ]),
    );
    throw revoked();
  }

  const iat = nowSeconds();
  const exp = Math.min(iat + POLICY.REFRESH_TTL / 1000, familyCapSeconds(row.client_kind, claims.fst));
  if (exp <= iat) throw new AppError('auth.errSessionExpired');
  const next = { jti: uuidv7(), user_id: row.user_id, issued_at: iat * 1000, expires_at: exp * 1000 };

  const [ins] = await d1(() =>
    env.DB.batch([
      env.DB.prepare(
        `INSERT INTO refresh_tokens (jti, user_id, family_id, client_kind, device_label, issued_at, expires_at)
         SELECT ?, user_id, family_id, client_kind, device_label, ?, ? FROM refresh_tokens
         WHERE jti = ? AND rotated_at IS NULL AND revoked_at IS NULL`,
      ).bind(next.jti, next.issued_at, next.expires_at, row.jti),
      env.DB.prepare(
        `UPDATE refresh_tokens SET rotated_at = ?, replaced_by = ? WHERE jti = ? AND rotated_at IS NULL AND revoked_at IS NULL`,
      ).bind(t, next.jti, row.jti),
    ]),
  );
  if ((ins?.meta.changes ?? 0) === 0) {
    // Lost a concurrent rotation: re-evaluate as a (probably in-grace) replay.
    if (depth > 0) throw revoked();
    return rotateRefresh(env, input, depth + 1);
  }
  const access = await signAccess(env, user.id, user.tokenVersion, claims.at, row.family_id, iat);
  return {
    userId: user.id,
    accessToken: access.token,
    refreshToken: await signRefreshForRow(env, next, extraBase),
    accessExp: access.exp,
    refreshExp: exp,
    familyId: row.family_id,
    clientKind: row.client_kind,
    issuedAt: iat,
  };
}

/** Revoke the family of a presented refresh token (native logout body). Invalid tokens are ignored. */
export async function revokeByRefreshToken(env: Env, token: string, userId: string): Promise<void> {
  try {
    const claims = await verifyJwt<RefreshExtra>(env.SECRET_KEY, 'refresh', token);
    if (claims.sub === userId) await revokeFamily(env, claims.fam);
  } catch (e) {
    if (!(e instanceof JwtError)) throw e;
  }
}
