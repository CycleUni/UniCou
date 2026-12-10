/**
 * For routes that change the account itself (sign-in methods, merging, deletion). With AUTH_BACKEND=uniauth the local
 * row only mirrors UniAuth's account (no password, no identities), so these are refused; the person does them in the
 * account centre (`account_center_url` of GET /config). Goes after requireAuth and before requireRecentSignIn, so
 * nobody is asked to sign in again for something that is refused anyway.
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { uniauthEnabled } from '../services/accounts/uniauth';

export const localAccountsOnly = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  if (uniauthEnabled(c.env)) throw new AppError('auth.errManagedByAccountCenter');
  await next();
};

/** The opposite: routes that only exist with AUTH_BACKEND=uniauth (404 otherwise). Goes after requireAuth. */
export const sharedAccountsOnly = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  if (!uniauthEnabled(c.env)) throw new AppError('common.errNotFound');
  await next();
};
