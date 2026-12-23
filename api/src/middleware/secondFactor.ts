/**
 * Admin API second factor (SDD §22.16, §22.39). Mount after requireAuth + requireGlobalRole('admin').
 *
 * Local accounts:
 *  - an admin with a passkey must have passed it in this sign-in session within POLICY.SECOND_FACTOR_TTL
 *    (403 auth.errSecondFactorRequired; the console asks for the passkey and retries);
 *  - with ADMIN_PASSKEY_REQUIRED=1, an admin without one is sent to register it first
 *    (403 auth.errSecondFactorEnrolRequired; /me/passkeys stays reachable).
 *
 * AUTH_BACKEND=uniauth: passkeys are CycleUni's; UniCou's own are not looked at.
 *  - with ADMIN_PASSKEY_REQUIRED=1 the session must come from a sign-in with anything but a password alone (passkey,
 *    Google, Apple, school), within the same TTL (startUniauthSession records it); 403 auth.errSecondFactorRequired with `via: 'account_center'`;
 *  - otherwise nothing is asked.
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
import { adminPasskeyRequired, countPasskeys, secondFactorVerifiedAt } from '../services/accounts/passkeys';
import { uniauthEnabled } from '../services/accounts/uniauth';
import { getAuth } from './auth';

export const requireSecondFactor = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const auth = getAuth(c);
  const passed = async () => {
    const at = await secondFactorVerifiedAt(c.env, auth.family, auth.userId);
    return at !== null && now() - at <= POLICY.SECOND_FACTOR_TTL;
  };
  if (uniauthEnabled(c.env)) {
    if (adminPasskeyRequired(c.env) && !(await passed())) {
      throw new AppError('auth.errSecondFactorRequired', { extra: { via: 'account_center' } });
    }
    return next();
  }
  if ((await countPasskeys(c.env, auth.userId)) === 0) {
    if (adminPasskeyRequired(c.env)) throw new AppError('auth.errSecondFactorEnrolRequired');
    return next();
  }
  if (!(await passed())) throw new AppError('auth.errSecondFactorRequired');
  return next();
};
