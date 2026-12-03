/**
 * Admin API second factor (SDD §22.16). Mount after requireAuth + requireGlobalRole('admin'):
 *  - an admin with a passkey must have passed it in this sign-in session within POLICY.SECOND_FACTOR_TTL
 *    (403 auth.errSecondFactorRequired; the console asks for the passkey and retries);
 *  - with ADMIN_PASSKEY_REQUIRED=1, an admin without one is sent to register it first
 *    (403 auth.errSecondFactorEnrolRequired; /me/passkeys stays reachable).
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
import { countPasskeys, secondFactorVerifiedAt } from '../services/accounts/passkeys';
import { getAuth } from './auth';

export const requireSecondFactor = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const auth = getAuth(c);
  const n = await countPasskeys(c.env, auth.userId);
  if (n === 0) {
    if (c.env.ADMIN_PASSKEY_REQUIRED === '1') throw new AppError('auth.errSecondFactorEnrolRequired');
    return next();
  }
  const at = await secondFactorVerifiedAt(c.env, auth.family, auth.userId);
  if (at === null || now() - at > POLICY.SECOND_FACTOR_TTL) throw new AppError('auth.errSecondFactorRequired');
  return next();
};
