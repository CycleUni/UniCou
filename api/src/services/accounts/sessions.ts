/**
 * Sessions: access + rotating refresh tokens (SDD §6.2, §6.5).
 *  - Each refresh JWT maps to one refresh_tokens row (jti); rows chain by family_id.
 *  - Rotation is one statement: a conditional UPDATE whose row, if it got one, is copied to the successor; only one
 *    concurrent rotation wins.
 *  - Within REFRESH_REPLAY_GRACE a replay of the just-rotated token returns the successor again
 *    (deterministic re-sign of the successor row); beyond it the whole family is revoked.
 *  - Families are bound to their channel: `web` only via cookie, `native` only via body.
 *  - D1 failure → 503, never 401 (do not log users out because of our outage).
 *  - AUTH_BACKEND=uniauth: each rotation asks UniAuth whether the session still stands (uniauthSession.ts). A slow answer about a session
 *    checked recently is not waited for: it is applied after the response, and may revoke what was just issued.
 *  - An exam-only family (exam_activity_id, docs/05-seb-api.md §4.2) stays one: each rotation copies the exam, judges
 *    again when it ends (seb/examSession.ts) and caps the access token there (the refresh token at EXAM_SESSION_MAX).
 */
import { and, eq, isNull, sql } from 'drizzle-orm';
import { getContext } from 'hono/context-storage';
import { createDb, refreshTokens, users, type Database, type Statement, runBatch, withDb, writtenRows } from '../../db';
import { read, readTogether, runRead, type Read } from '../../db/read';
import type { AppEnv, Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { JwtError, signJwt, verifyJwt, verifyJwtSignature } from '../../lib/jwt';
import { log } from '../../lib/log';
import { captureError } from '../../lib/sentry';
import { POLICY } from '../../lib/policy';
import { now, nowSeconds } from '../../lib/time';
import { writeTogether } from '../../lib/writeTogether';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { deleteUserTokens } from '../notify/deviceTokens';
import { forgetConsent, refreshMirror, uniauthEnabled } from './uniauth';
import type { UniAuthSessionCheck } from '../../lib/uniauth';
import { deleteAccountOfUniauth } from './uniauthDeletion';
import { answerSoon, ask, type AskResult, type SessionStamp, verdictOf } from './uniauthSession';
import { noticeRead, type SiteNotice } from '../system/notice';
import { accountRead, findUserById, type Me, type UserRow } from './users';
import { examClaim, examSessionEnded, type ExamScope } from '../seb/examScope';
import { examSessionScope } from '../seb/examSession';

export type ClientKind = 'web' | 'native';
export type RefreshChannel = 'cookie' | 'body';

export interface RefreshExtra {
  fam: string;
  ck: ClientKind;
  /** Family start (epoch s): when the interactive sign-in was. */
  fst: number;
  /** auth_time of the original interactive sign-in. */
  at: number;
  /** 1 on an exam-only family, so that its expired token is answered auth.errExamSessionEnded. */
  ex?: 1;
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
  /** An exam-only session: what it is for and when it ends. */
  exam: ExamScope | null;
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
  auth_token_version: number | null;
  auth_checked_at: number | null;
  exam_activity_id: string | null;
}

/**
 * Access-token lifetime. The App keeps its token on the device (secure storage), so a longer one lets a cold start
 * skip the refresh; every request still re-reads the account and this device's refresh family, so a ban, sign-out or
 * "log out everywhere" still ends it at once. What waits for the next refresh is a UniAuth-side change (password,
 * lock): up to ACCESS_TTL_NATIVE for the App, ACCESS_TTL for the web.
 */
export function accessTtlSeconds(ck: ClientKind): number {
  return (ck === 'native' ? POLICY.ACCESS_TTL_NATIVE : POLICY.ACCESS_TTL) / 1000;
}

async function d1<T>(fn: () => Promise<T>): Promise<T> {
  try {
    return await fn();
  } catch (e) {
    throw new AppError('common.errUnavailable', { cause: e, extra: { reason: 'db' } });
  }
}

async function signAccess(
  env: Env,
  userId: string,
  tv: number,
  authTime: number,
  fam: string,
  ck: ClientKind,
  iat: number,
  exam: ExamScope | null = null,
): Promise<{ token: string; exp: number }> {
  const exp = Math.min(iat + accessTtlSeconds(ck), exam === null ? Number.POSITIVE_INFINITY : Math.floor(exam.until / 1000));
  const extra = { auth_time: authTime, fam, tv, ...(exam === null ? {} : { exam: examClaim(exam) }) };
  return { token: await signJwt(env.SECRET_KEY, 'access', userId, extra, { iat, exp }), exp };
}

/**
 * The refresh expiry of a family. An exam-only one is capped at its longest possible life (EXAM_SESSION_MAX after the
 * sign-in, [fst]), not at the current end: a time extension granted after the last rotation must still let it refresh.
 * Each rotation judges the end again (examSessionScope), and only the access token stops at it.
 */
const examCap = (exp: number, exam: ExamScope | null, fst: number) =>
  exam === null ? exp : Math.min(exp, fst + Math.floor(POLICY.EXAM_SESSION_MAX / 1000));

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
  opts: {
    deviceLabel?: string | null;
    authTime?: number;
    /** AUTH_BACKEND=uniauth: the account's token version UniAuth answered for this sign-in. */
    authTokenVersion?: number;
    /** An exam-only session (Safe Exam Browser sign-in): good for that exam alone, until its end. */
    exam?: ExamScope;
    /** What is written with the new session, in its statement (writeTogether): the audit row, the second factor. */
    also?: (db: Database, session: { userId: string; familyId: string }) => readonly Statement[];
  } = {},
): Promise<IssuedSession> {
  const iat = nowSeconds();
  const familyId = uuidv7();
  const authTime = opts.authTime ?? iat;
  const exam = opts.exam ?? null;
  const exp = examCap(iat + POLICY.REFRESH_TTL / 1000, exam, iat);
  const row = { jti: uuidv7(), user_id: userId, issued_at: iat * 1000, expires_at: exp * 1000 };
  const db = createDb(env.UNICOU_DB);
  const insert = db.insert(refreshTokens).values({
    jti: row.jti,
    userId,
    familyId,
    clientKind,
    deviceLabel: opts.deviceLabel?.slice(0, 60) ?? null,
    issuedAt: row.issued_at,
    expiresAt: row.expires_at,
    ...(opts.authTokenVersion === undefined ? {} : { authTokenVersion: opts.authTokenVersion, authCheckedAt: now() }),
    examActivityId: exam?.activityId ?? null,
  });
  await d1(() => writeTogether(db, [insert, ...(opts.also?.(db, { userId, familyId }) ?? [])]));
  const access = await signAccess(env, userId, tokenVersion, authTime, familyId, clientKind, iat, exam);
  const refreshToken = await signRefreshForRow(env, row, {
    fam: familyId,
    ck: clientKind,
    fst: iat,
    at: authTime,
    ...(exam === null ? {} : { ex: 1 as const }),
  });
  return {
    userId,
    accessToken: access.token,
    refreshToken,
    accessExp: access.exp,
    refreshExp: exp,
    familyId,
    clientKind,
    issuedAt: iat,
    exam,
  };
}

/** Revoke every live refresh token of a family (for db.batch). */
export function revokeFamilyUpdate(db: Database, familyId: string) {
  return db
    .update(refreshTokens)
    .set({ revokedAt: now() })
    .where(and(eq(refreshTokens.familyId, familyId), isNull(refreshTokens.revokedAt)));
}

export async function revokeFamily(env: Env, familyId: string): Promise<void> {
  await d1(() => revokeFamilyUpdate(createDb(env.UNICOU_DB), familyId));
}

/**
 * Bump token_version, revoke every live refresh row and forget the user's devices, so no push reaches a device that is
 * signed out (spread into db.batch).
 */
export function revokeAllForUser(db: Database, userId: string) {
  return [
    db
      .update(users)
      .set({ tokenVersion: sql`${users.tokenVersion} + 1`, homeLiveUntil: null, updatedAt: now() })
      .where(eq(users.id, userId)),
    db
      .update(refreshTokens)
      .set({ revokedAt: now() })
      .where(and(eq(refreshTokens.userId, userId), isNull(refreshTokens.revokedAt))),
    deleteUserTokens(db, userId),
  ] as const;
}

export function familyClientKindRead(db: Database, familyId: string): Read<ClientKind | null> {
  const family = db
    .select({ client_kind: refreshTokens.clientKind })
    .from(refreshTokens)
    .where(eq(refreshTokens.familyId, familyId))
    .limit(1);
  return read([family], ([[row]]) => row?.client_kind ?? null);
}

export interface RefreshInput {
  token: string;
  channel: RefreshChannel;
  meta: RequestMeta;
}

const revoked = () => new AppError('auth.errSessionRevoked');

const refreshRowCols = {
  jti: refreshTokens.jti,
  user_id: refreshTokens.userId,
  family_id: refreshTokens.familyId,
  client_kind: refreshTokens.clientKind,
  device_label: refreshTokens.deviceLabel,
  issued_at: refreshTokens.issuedAt,
  expires_at: refreshTokens.expiresAt,
  rotated_at: refreshTokens.rotatedAt,
  replaced_by: refreshTokens.replacedBy,
  revoked_at: refreshTokens.revokedAt,
  auth_token_version: refreshTokens.authTokenVersion,
  auth_checked_at: refreshTokens.authCheckedAt,
  exam_activity_id: refreshTokens.examActivityId,
};

const refreshRowStmt = (db: Database, jti: string) =>
  db.select(refreshRowCols).from(refreshTokens).where(eq(refreshTokens.jti, jti)).limit(1);

async function refreshRow(db: Database, jti: string): Promise<RefreshRow | null> {
  const [row] = await d1(() => refreshRowStmt(db, jti));
  return row ?? null;
}

/** A rotation also hands back the profile it read, so the route answers without reading it again. */
export interface RotatedSession extends IssuedSession {
  /** With the site notice, like GET /me: an App that starts with a refresh need not ask GET /status for it. */
  me: Me & { site_notice: SiteNotice | null };
}

/** What UniAuth's answer meant for a rotation; [late]: the answer has yet to come, and is applied once the response is out. */
interface Confirmed {
  stamp: SessionStamp;
  changed: boolean;
  late?: () => Promise<void>;
}

export async function rotateRefresh(env: Env, input: RefreshInput): Promise<RotatedSession> {
  const { session, late } = await rotate(env, input);
  if (late !== undefined) getContext<AppEnv>().executionCtx.waitUntil(late());
  return session;
}

async function rotate(
  env: Env,
  input: RefreshInput,
  depth = 0,
  preconfirmed?: Confirmed,
): Promise<{ session: RotatedSession; late: Confirmed['late'] }> {
  let claims;
  try {
    claims = await verifyJwt<RefreshExtra>(env.SECRET_KEY, 'refresh', input.token);
  } catch (e) {
    if (e instanceof JwtError) throw e.reason === 'expired' ? await expiredError(env, input.token) : revoked();
    throw e;
  }
  const db = createDb(env.UNICOU_DB);
  const askUa = uniauthEnabled(env) && preconfirmed === undefined ? ask(env, claims.sub).catch(() => 'unreachable' as const) : null;
  // The token, its account (checked below) and the profile the response carries, in one statement.
  const found = await d1(() =>
    runRead(
      db,
      readTogether({
        row: read([refreshRowStmt(db, claims.jti)], ([[r]]): RefreshRow | null => r ?? null),
        account: accountRead(db, claims.sub, uniauthEnabled(env)),
        notice: noticeRead(db),
      }),
    ),
  );
  const row = found.row;
  if (row === null || row.user_id !== claims.sub || row.family_id !== claims.fam) throw revoked();
  if (row.revoked_at !== null) throw revoked();

  const expected: RefreshChannel = row.client_kind === 'web' ? 'cookie' : 'body';
  if (input.channel !== expected) {
    await d1(() =>
      runBatch(db, [
        revokeFamilyUpdate(db, row.family_id),
        auditInsert(db, {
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

  let user = found.account.user;
  if (user === null) throw revoked();
  if (user.is_banned || !user.is_active) throw new AppError('auth.errAccountDisabled');

  let stamp: SessionStamp = { authTokenVersion: row.auth_token_version, authCheckedAt: row.auth_checked_at };
  let confirmed = preconfirmed;
  if (uniauthEnabled(env)) {
    if (confirmed === undefined) {
      const asked = askUa ?? ask(env, row.user_id);
      const mirror = user;
      const confirm = (check: AskResult) => confirmWithUniauth(env, row, mirror, claims.fst * 1000, input.meta, check);
      const check = await answerSoon(env, asked, stamp);
      confirmed = check === 'late' ? { stamp, changed: false, late: () => confirmLate(env, row, asked, confirm) } : await confirm(check);
    }
    stamp = confirmed.stamp;
    // UniAuth changed the name, address or terms: answer with the updated row.
    if (confirmed.changed) user = (await d1(() => findUserById(env, row.user_id))) ?? user;
  }

  const me = { ...found.account.profile(user), site_notice: found.notice };
  const t = now();
  const extraBase = {
    fam: row.family_id,
    ck: row.client_kind,
    fst: claims.fst,
    at: claims.at,
    ...(row.exam_activity_id === null ? {} : { ex: 1 as const }),
  };
  let exam: ExamScope | null = null;
  if (row.exam_activity_id !== null) {
    exam = await examSessionScope(env, row.exam_activity_id, row.user_id, claims.fst * 1000, t);
    if (exam === null) {
      await d1(() => revokeFamilyUpdate(db, row.family_id));
      throw examSessionEnded();
    }
  }

  if (row.rotated_at !== null) {
    if (t - row.rotated_at <= POLICY.REFRESH_REPLAY_GRACE && row.replaced_by !== null) {
      const succ = await refreshRow(db, row.replaced_by);
      if (succ !== null && succ.revoked_at === null) {
        const iat = nowSeconds();
        const access = await signAccess(env, user.id, user.token_version, claims.at, row.family_id, row.client_kind, iat, exam);
        const session = {
          userId: user.id,
          me,
          accessToken: access.token,
          refreshToken: await signRefreshForRow(env, succ, extraBase),
          accessExp: access.exp,
          refreshExp: Math.floor(succ.expires_at / 1000),
          familyId: row.family_id,
          clientKind: row.client_kind,
          issuedAt: iat,
          exam,
        };
        return { session, late: confirmed?.late };
      }
    }
    await d1(() =>
      runBatch(db, [
        revokeFamilyUpdate(db, row.family_id),
        auditInsert(db, {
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
  const exp = examCap(iat + POLICY.REFRESH_TTL / 1000, exam, claims.fst);
  if (exp <= iat) throw exam === null ? new AppError('auth.errSessionExpired') : examSessionEnded();
  const next = { jti: uuidv7(), user_id: row.user_id, issued_at: iat * 1000, expires_at: exp * 1000 };
  // The UPDATE gets the row only while it is still current. A concurrent rotation waits for its row lock, then finds the row
  // rotated and updates nothing, so nothing is copied either: one of them wins.
  const ins = await d1(() =>
    db.execute(sql`
      WITH cur AS (
        UPDATE refresh_tokens SET rotated_at = ${t}, replaced_by = ${next.jti}
         WHERE jti = ${row.jti} AND rotated_at IS NULL AND revoked_at IS NULL
        RETURNING user_id, family_id, client_kind, device_label, exam_activity_id
      )
      INSERT INTO refresh_tokens (jti, user_id, family_id, client_kind, device_label, issued_at, expires_at,
                                  auth_token_version, auth_checked_at, exam_activity_id)
      SELECT ${next.jti}::text, user_id, family_id, client_kind, device_label, ${next.issued_at}::bigint, ${next.expires_at}::bigint,
             ${stamp.authTokenVersion}::bigint, ${stamp.authCheckedAt}::bigint, exam_activity_id
        FROM cur`),
  );
  if (writtenRows(ins) === 0) {
    // Lost a concurrent rotation: re-evaluate as a (probably in-grace) replay.
    if (depth > 0) throw revoked();
    return rotate(env, input, depth + 1, confirmed);
  }
  const access = await signAccess(env, user.id, user.token_version, claims.at, row.family_id, row.client_kind, iat, exam);
  const session = {
    userId: user.id,
    me,
    accessToken: access.token,
    refreshToken: await signRefreshForRow(env, next, extraBase),
    accessExp: access.exp,
    refreshExp: exp,
    familyId: row.family_id,
    clientKind: row.client_kind,
    issuedAt: iat,
    exam,
  };
  return { session, late: confirmed?.late };
}

/** Which "signed out" an expired refresh token gets: an exam-only one says that the exam's session is over. */
async function expiredError(env: Env, token: string): Promise<AppError> {
  const claims = await verifyJwtSignature<RefreshExtra>(env.SECRET_KEY, 'refresh', token);
  return claims.ex === 1 ? examSessionEnded() : new AppError('auth.errSessionExpired');
}

/**
 * AUTH_BACKEND=uniauth, before a rotation: revoke the family when UniAuth says so, refuse it when UniAuth has been
 * silent too long, else answer what the next row records. A changed name, address or terms are picked up here too.
 * An account UniAuth says its owner deleted is deleted here as well: normally its account.deleted event did that already.
 */
async function confirmWithUniauth(
  env: Env,
  row: RefreshRow,
  mirror: UserRow,
  startedAt: number,
  meta: RequestMeta,
  check: AskResult,
): Promise<Confirmed> {
  const verdict = verdictOf(env, check, { authTokenVersion: row.auth_token_version, authCheckedAt: row.auth_checked_at }, startedAt);
  // An outage, not a verdict on the account: issue nothing, but keep the session, so it carries on once UniAuth answers
  // (a page left open overnight that wakes during the outage is not sent to sign in again).
  if (verdict.kind === 'stale') throw new AppError('common.errUnavailable', { extra: { reason: verdict.reason } });
  if (verdict.kind === 'revoke') {
    if (verdict.reason === 'deleted' && verdict.byPerson) {
      try {
        await deleteAccountOfUniauth(env, row.user_id);
        log('warn', { msg: 'uniauth.deleted_at_refresh', user_id: row.user_id });
      } catch (e) {
        // Not revoked: the session is what brings the next attempt.
        captureError(e, { userId: row.user_id, route: 'uniauth:deleted_at_refresh' });
        throw new AppError('common.errUnavailable', { cause: e, extra: { reason: 'uniauth_deletion' } });
      }
    }
    const db = createDb(env.UNICOU_DB);
    await d1(() =>
      runBatch(db, [
        revokeFamilyUpdate(db, row.family_id),
        auditInsert(db, {
          actorId: row.user_id,
          action: 'auth.refresh_uniauth_revoked',
          targetType: 'refresh_family',
          targetId: row.family_id,
          details: { reason: verdict.reason },
          ...meta,
        }),
      ]),
    );
    throw verdict.reason === 'locked' ? new AppError('auth.errAccountDisabled') : revoked();
  }
  return { stamp: verdict.stamp, changed: await applySessionCheck(env, mirror, verdict.check) };
}

/**
 * UniAuth's answer to a rotation that did not wait for it: a refusal revokes the family, the new tokens included; otherwise the session
 * counts as checked now. No answer, or one that decides nothing, leaves the last check where it was, so checkGraceMs still ends the wait.
 * Never throws. Runs after the response, when the request's own database client is closed.
 */
function confirmLate(
  env: Env,
  row: RefreshRow,
  asked: Promise<AskResult>,
  confirm: (check: AskResult) => Promise<Confirmed>,
): Promise<void> {
  return withDb(undefined, async () => {
    try {
      const check = await asked;
      if (check === 'unreachable' || check === 'refused') return; // logged by ask()
      const { stamp } = await confirm(check);
      await createDb(env.UNICOU_DB)
        .update(refreshTokens)
        .set({ authTokenVersion: stamp.authTokenVersion, authCheckedAt: stamp.authCheckedAt })
        .where(and(eq(refreshTokens.familyId, row.family_id), isNull(refreshTokens.rotatedAt), isNull(refreshTokens.revokedAt)));
    } catch (e) {
      // An AppError below 500 is the refusal itself, already carried out.
      if (!(e instanceof AppError) || e.status >= 500) captureError(e, { userId: row.user_id, route: 'uniauth:late_check' });
    }
  });
}

/**
 * Copy what UniAuth said about a confirmed session (name, address, new terms) into the account; true when something changed.
 * Best effort: a stale mirror must not end a session UniAuth just confirmed.
 */
export async function applySessionCheck(env: Env, mirror: UserRow, check: UniAuthSessionCheck | null): Promise<boolean> {
  if (check?.user === undefined) return false;
  let changed = false;
  try {
    changed = await refreshMirror(env, mirror, check.user);
    if (check.consentsOutdated && mirror.terms_accepted_at !== null) {
      await forgetConsent(env, mirror.id);
      changed = true;
    }
  } catch (e) {
    log('warn', { msg: 'uniauth.mirror_refresh_failed', err: e instanceof Error ? e.message : String(e) });
  }
  return changed;
}

/**
 * Revoke the family of a presented refresh token (native logout body), unless it is [revokedFamily], which the caller
 * has just revoked. Invalid tokens are ignored.
 */
export async function revokeByRefreshToken(env: Env, token: string, userId: string, revokedFamily: string): Promise<void> {
  try {
    const claims = await verifyJwt<RefreshExtra>(env.SECRET_KEY, 'refresh', token);
    if (claims.sub === userId && claims.fam !== revokedFamily) await revokeFamily(env, claims.fam);
  } catch (e) {
    if (!(e instanceof JwtError)) throw e;
  }
}
