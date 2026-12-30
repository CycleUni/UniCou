/**
 * Web session cookies (SDD §6.4). All host-only (no Domain), set by the API Worker:
 *   __Host-uc_at    access   HttpOnly Secure Lax    Path=/
 *   __Secure-uc_rt  refresh  HttpOnly Secure Strict Path=/api/v1/auth/
 *   uc_session=1    hint     Secure Lax (JS-readable, same-origin D phase only)
 *   uc_access=1     hint     Secure Lax, expires 30 s before the access token
 * After a sign-out: uc_signed_out (signedOut.ts), Secure Lax, JS-readable.
 */
import type { Context } from 'hono';
import { deleteCookie, setCookie } from 'hono/cookie';
import type { AppEnv } from '../env';
import { cookieValues } from './cookies';
import { COOKIE_SIGNED_OUT, SIGNED_OUT_MAX_AGE } from './signedOut';
import { now } from './time';

export const COOKIE_ACCESS = '__Host-uc_at';
export const COOKIE_REFRESH = '__Secure-uc_rt';
export const COOKIE_SESSION_HINT = 'uc_session';
export const COOKIE_ACCESS_HINT = 'uc_access';
export const REFRESH_COOKIE_PATH = '/api/v1/auth/';

export interface WebSessionTokens {
  access: string;
  refresh: string;
  /** Epoch seconds. */
  accessExp: number;
  refreshExp: number;
  /** Epoch seconds now. */
  now: number;
}

export function setWebSession(c: Context<AppEnv>, t: WebSessionTokens): void {
  const accessMaxAge = Math.max(0, t.accessExp - t.now);
  const refreshMaxAge = Math.max(0, t.refreshExp - t.now);
  setCookie(c, COOKIE_ACCESS, t.access, { httpOnly: true, secure: true, sameSite: 'Lax', path: '/', maxAge: accessMaxAge });
  setCookie(c, COOKIE_REFRESH, t.refresh, {
    httpOnly: true,
    secure: true,
    sameSite: 'Strict',
    path: REFRESH_COOKIE_PATH,
    maxAge: refreshMaxAge,
  });
  setCookie(c, COOKIE_SESSION_HINT, '1', { secure: true, sameSite: 'Lax', path: '/', maxAge: refreshMaxAge });
  setCookie(c, COOKIE_ACCESS_HINT, '1', { secure: true, sameSite: 'Lax', path: '/', maxAge: Math.max(0, accessMaxAge - 30) });
  if (cookieValues(c.req.header('Cookie'), COOKIE_SIGNED_OUT).length > 0) deleteCookie(c, COOKIE_SIGNED_OUT, { secure: true, path: '/' });
}

export function clearWebSession(c: Context<AppEnv>): void {
  deleteCookie(c, COOKIE_ACCESS, { secure: true, path: '/' });
  deleteCookie(c, COOKIE_REFRESH, { secure: true, path: REFRESH_COOKIE_PATH });
  deleteCookie(c, COOKIE_SESSION_HINT, { secure: true, path: '/' });
  deleteCookie(c, COOKIE_ACCESS_HINT, { secure: true, path: '/' });
}

/** This browser was signed out: its next sign-in through CycleUni has to be a new one (signedOut.ts). */
export function markSignedOut(c: Context<AppEnv>): void {
  setCookie(c, COOKIE_SIGNED_OUT, String(now()), { secure: true, sameSite: 'Lax', path: '/', maxAge: SIGNED_OUT_MAX_AGE });
}
