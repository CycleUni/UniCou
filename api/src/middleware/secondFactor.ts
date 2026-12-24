/**
 * Admin API two-step verification (SDD §22.16, §22.39). `secondFactorGate()` is the sign-in check, which also reads what
 * this one judges (one statement), and the check itself, to mount after requireGlobalRole('admin').
 * Whatever counts, counts for POLICY.SECOND_FACTOR_TTL per sign-in session.
 *
 * ADMIN_PASSKEY_REQUIRED=1, whoever owns the accounts: the session must have been signed in with a passkey, Google, Apple
 * or a school; a password alone is refused.
 *  - Local accounts: a password followed by the passkey step counts too (403 auth.errSecondFactorRequired; the console
 *    asks for the passkey and retries). An admin without a passkey is sent to add one or to sign in another way
 *    (403 auth.errSecondFactorEnrolRequired; /me/passkeys stays reachable).
 *  - AUTH_BACKEND=uniauth: passkeys are CycleUni's, UniCou's own are not looked at. 403 auth.errSecondFactorRequired with
 *    `via: 'account_center'`: sign in again there.
 *
 * Otherwise:
 *  - local accounts: an admin with a passkey must have passed it in this session, however it was signed in;
 *  - AUTH_BACKEND=uniauth: nothing is asked.
 */
import type { MiddlewareHandler } from 'hono';
import { read, readTogether } from '../db/read';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
import { adminTwoStepRequired, passkeyCountRead, secondFactorRead } from '../services/accounts/passkeys';
import { uniauthEnabled } from '../services/accounts/uniauth';
import { signedInWith } from './auth';

export function secondFactorGate(): { signedIn: MiddlewareHandler<AppEnv>; requireSecondFactor: MiddlewareHandler<AppEnv> } {
  const account = signedInWith((db, userId, c, family) => {
    const shared = uniauthEnabled(c.env);
    return readTogether({
      factor: shared && !adminTwoStepRequired(c.env) ? read([], () => null) : secondFactorRead(db, family, userId),
      passkeys: shared ? read([], () => 0) : passkeyCountRead(db, userId),
    });
  });
  const requireSecondFactor: MiddlewareHandler<AppEnv> = async (c, next) => {
    const required = adminTwoStepRequired(c.env);
    const shared = uniauthEnabled(c.env);
    if (shared && !required) return next();
    const { factor, passkeys } = account.of(c);
    const passed = factor !== null && now() - factor.at <= POLICY.SECOND_FACTOR_TTL && (required || factor.method === 'passkey');
    if (passed) return next();
    if (shared) throw new AppError('auth.errSecondFactorRequired', { extra: { via: 'account_center' } });
    if (passkeys > 0) throw new AppError('auth.errSecondFactorRequired');
    if (required) throw new AppError('auth.errSecondFactorEnrolRequired');
    return next();
  };
  return { signedIn: account.guard, requireSecondFactor };
}
