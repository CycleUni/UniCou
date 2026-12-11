/**
 * Admin API second factor (SDD §22.16). Mount after requireAuth + requireGlobalRole('admin'):
 *  - an admin with a passkey must have passed it in this sign-in session within POLICY.SECOND_FACTOR_TTL
 *    (403 auth.errSecondFactorRequired; the console asks for the passkey and retries);
 *  - UA_STANDING=mirror (under AUTH_BACKEND=uniauth): no check here, UniAuth enforces the passkey for staff (see below);
 *  - with ADMIN_PASSKEY_REQUIRED=1, an admin without one is sent to register it first
 *    (403 auth.errSecondFactorEnrolRequired; /me/passkeys stays reachable).
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
import { standingMode } from '../services/accounts/standing';
import { countPasskeys, secondFactorVerifiedAt } from '../services/accounts/passkeys';
import { getAuth } from './auth';

export const requireSecondFactor = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  // UA_STANDING=mirror: admin power only exists for UniAuth staff, and UniAuth requires a passkey of every staff account in
  // production (no passkey = dormant roles = no power; `passkey_required` signs in only with one). So there is nothing for UniCou to
  // check, and UniCou's own passkeys stop mattering for the admin API (UniAuth docs/08 A2, D.2). Local mode keeps the rule below.
  if (standingMode(c.env) === 'mirror') return next();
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
