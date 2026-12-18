/**
 * AUTH_BACKEND=uniauth: what UniAuth says about a session when its refresh token is rotated (SDD §22.39; UniAuth
 * docs/02-rpc-api.md §3.2). A password change or reset, a lock, a deletion or an unconfirmed address ends it. When
 * UniAuth cannot be reached the session carries on for a grace period counted from its last successful check, so an
 * outage there does not sign everybody out here.
 */
import type { Env } from '../../env';
import { log } from '../../lib/log';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import type { UniAuthResult, UniAuthSessionCheck } from '../../lib/uniauth';

export interface SessionStamp {
  /** UniAuth's token version when the family started (null: not recorded yet). */
  authTokenVersion: number | null;
  authCheckedAt: number | null;
}

export type SessionVerdict =
  | { kind: 'ok'; stamp: SessionStamp; check: UniAuthSessionCheck | null }
  /** UniAuth gave a definite answer: the session is revoked. */
  | { kind: 'revoke'; reason: 'locked' | 'deleted' | 'not_found' | 'credentials_changed' | 'email_unverified' }
  /** Unreachable for longer than the grace period: nothing is issued until UniAuth answers again (503); the session stays. */
  | { kind: 'stale' };

export function checkGraceMs(env: Env): number {
  const raw = env.UNIAUTH_CHECK_GRACE_HOURS?.trim();
  const hours = raw ? Number(raw) : Number.NaN;
  return Number.isFinite(hours) && hours >= 0 ? hours * 3_600_000 : POLICY.UNIAUTH_CHECK_GRACE;
}

export async function ask(env: Env, userId: string): Promise<UniAuthSessionCheck | null> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    const r = await Promise.race<UniAuthResult<UniAuthSessionCheck>>([
      env.UNICOU_AUTH.checkSession({ userId }),
      new Promise((_, reject) => {
        timer = setTimeout(() => {
          reject(new Error('timeout'));
        }, POLICY.UNIAUTH_TIMEOUT);
      }),
    ]);
    if (r.ok) return r.data;
    log('warn', { msg: 'uniauth.check_session_failed', code: r.code });
  } catch (e) {
    log('warn', { msg: 'uniauth.check_session_unreachable', err: e instanceof Error ? e.message : String(e) });
  } finally {
    clearTimeout(timer);
  }
  return null;
}

/** [startedAt] (ms) stands in for the last check of a session that was never checked. */
export async function checkUniauthSession(env: Env, userId: string, stamp: SessionStamp, startedAt: number): Promise<SessionVerdict> {
  const check = await ask(env, userId);
  if (check === null) {
    const since = stamp.authCheckedAt ?? startedAt;
    return now() - since > checkGraceMs(env) ? { kind: 'stale' } : { kind: 'ok', stamp, check: null };
  }
  if (check.status === 'not_found') {
    // An account UniAuth never had (a UniCou school sign-in) has no recorded version: nothing to check.
    if (stamp.authTokenVersion !== null) return { kind: 'revoke', reason: 'not_found' };
    return { kind: 'ok', stamp: { authTokenVersion: null, authCheckedAt: now() }, check: null };
  }
  if (check.status !== 'ok') return { kind: 'revoke', reason: check.status };
  if (check.user?.emailVerified === false) return { kind: 'revoke', reason: 'email_unverified' };
  if (stamp.authTokenVersion !== null && stamp.authTokenVersion !== check.tokenVersion) {
    return { kind: 'revoke', reason: 'credentials_changed' };
  }
  return { kind: 'ok', stamp: { authTokenVersion: check.tokenVersion, authCheckedAt: now() }, check };
}
