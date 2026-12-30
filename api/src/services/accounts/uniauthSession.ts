/**
 * AUTH_BACKEND=uniauth: what UniAuth says about a session when its refresh token is rotated (SDD §22.39; UniAuth
 * docs/02-rpc-api.md §3.2). A password change or reset, a lock, a deletion or an unconfirmed address ends it; a deletion
 * by the person also deletes the account here (confirmWithUniauth in sessions.ts), in case the account.deleted event was lost. When
 * UniAuth cannot be reached the session carries on for a grace period counted from its last successful check, so an
 * outage there does not sign everybody out here.
 */
import type { Env } from '../../env';
import { log } from '../../lib/log';
import { POLICY } from '../../lib/policy';
import { callAuth, READ_RETRIES } from '../../lib/uniauthCall';
import { now } from '../../lib/time';
import type { UniAuthSessionCheck } from '../../lib/uniauth';

export interface SessionStamp {
  /** UniAuth's token version when the family started (null: not recorded yet). */
  authTokenVersion: number | null;
  authCheckedAt: number | null;
}

export type SessionVerdict =
  | { kind: 'ok'; stamp: SessionStamp; check: UniAuthSessionCheck | null }
  /** UniAuth gave a definite answer: the session is revoked. */
  | { kind: 'revoke'; reason: 'locked' | 'not_found' | 'credentials_changed' | 'email_unverified' }
  /**
   * [byPerson]: UniAuth says the person deleted the account, so its data goes here too. False for an account merged into
   * another one (its data belongs to that one) and when UniAuth does not say (an older version, a reason not known here).
   */
  | { kind: 'revoke'; reason: 'deleted'; byPerson: boolean }
  /** Nothing is issued until UniAuth answers again (503); the session stays. [reason] classifies it for logs/Sentry:
   * 'uniauth_stale' = unreachable past the grace period, 'uniauth_refused' = a definite ok:false refusal. */
  | { kind: 'stale'; reason: 'uniauth_stale' | 'uniauth_refused' };

export function checkGraceMs(env: Env): number {
  const raw = env.UNIAUTH_CHECK_GRACE_HOURS?.trim();
  const hours = raw ? Number(raw) : Number.NaN;
  return Number.isFinite(hours) && hours >= 0 ? hours * 3_600_000 : POLICY.UNIAUTH_CHECK_GRACE;
}

/** 'unreachable': no usable answer (throw/timeout/breaker, or UniAuth answering errUnavailable — it is up
 * but cannot answer right now) — the grace period applies. 'refused': UniAuth answered ok:false with any
 * other code, a definite refusal (misconfigured client, forbidden): no grace, but no revocation either. */
export type AskResult = UniAuthSessionCheck | 'unreachable' | 'refused';

export async function ask(env: Env, userId: string): Promise<AskResult> {
  try {
    // checkSession is a pure read, so one retry is safe — and needed: past the grace period this answer is
    // one-shot, so a single transient failure would surface as "service unavailable" on app open. An ok:false
    // answer is returned, not thrown, so it is never retried; below, errUnavailable still gets the grace
    // period and a definite refusal still does not.
    const r = await callAuth(() => env.UNICOU_AUTH.checkSession({ userId }), { name: 'checkSession', retries: READ_RETRIES });
    if (r.ok) return r.data;
    // errUnavailable is UniAuth saying it cannot answer right now, not a verdict on the session:
    // it counts as unreachable, so the grace period applies exactly as for a throw or a timeout.
    if (r.code === 'common.errUnavailable') {
      log('warn', { msg: 'uniauth.check_session_unreachable', err: r.code });
      return 'unreachable';
    }
    log('error', { msg: 'uniauth.check_session_refused', code: r.code });
    return 'refused';
  } catch (e) {
    // A throw, a timeout or an open breaker: no usable answer, so the grace period applies. Only an answered
    // ok:false above can be 'refused', and that path returns before this catch can be reached.
    log('warn', { msg: 'uniauth.check_session_unreachable', err: e instanceof Error ? e.message : String(e) });
    return 'unreachable';
  }
}

/** Evaluate a fetched UniAuth session check against the stored session stamp. */
export function verdictOf(env: Env, check: AskResult, stamp: SessionStamp, startedAt: number): SessionVerdict {
  if (check === 'refused') return { kind: 'stale', reason: 'uniauth_refused' };
  if (check === 'unreachable') {
    const since = stamp.authCheckedAt ?? startedAt;
    return now() - since > checkGraceMs(env) ? { kind: 'stale', reason: 'uniauth_stale' } : { kind: 'ok', stamp, check: null };
  }
  if (check.status === 'not_found') {
    // An account UniAuth never had (a UniCou school sign-in) has no recorded version: nothing to check.
    if (stamp.authTokenVersion !== null) return { kind: 'revoke', reason: 'not_found' };
    return { kind: 'ok', stamp: { authTokenVersion: null, authCheckedAt: now() }, check: null };
  }
  if (check.status === 'deleted') return { kind: 'revoke', reason: 'deleted', byPerson: check.deletion === 'account' };
  if (check.status !== 'ok') return { kind: 'revoke', reason: check.status };
  if (check.user?.emailVerified === false) return { kind: 'revoke', reason: 'email_unverified' };
  if (stamp.authTokenVersion !== null && stamp.authTokenVersion !== check.tokenVersion) {
    return { kind: 'revoke', reason: 'credentials_changed' };
  }
  return { kind: 'ok', stamp: { authTokenVersion: check.tokenVersion, authCheckedAt: now() }, check };
}

/**
 * [asked]'s answer, or 'late' when it takes longer than POLICY.UNIAUTH_REFRESH_WAIT and this session may go on without it for now: the
 * session was checked before, recently enough that it would also go on if UniAuth could not be reached at all (checkGraceMs).
 */
export async function answerSoon(env: Env, asked: Promise<AskResult>, stamp: SessionStamp): Promise<AskResult | 'late'> {
  if (stamp.authTokenVersion === null || stamp.authCheckedAt === null || now() - stamp.authCheckedAt > checkGraceMs(env)) return asked;
  let timer: ReturnType<typeof setTimeout> | undefined;
  const late = new Promise<'late'>((resolve) => {
    timer = setTimeout(() => {
      resolve('late');
    }, POLICY.UNIAUTH_REFRESH_WAIT);
  });
  try {
    return await Promise.race([asked, late]);
  } finally {
    clearTimeout(timer);
  }
}

/** [startedAt] (ms) stands in for the last check of a session that was never checked. */
export async function checkUniauthSession(env: Env, userId: string, stamp: SessionStamp, startedAt: number): Promise<SessionVerdict> {
  return verdictOf(env, await ask(env, userId), stamp, startedAt);
}
