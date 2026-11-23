/** Route-layer helpers (no SQL here; routes only shape requests/responses). */
import type { Context } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { getOriginConfig } from '../lib/origins';
import { setWebSession } from '../lib/session';
import type { RequestMeta } from '../services/admin/audit';
import type { ClientKind, IssuedSession } from '../services/accounts/sessions';
import { loadMe, type UserRow } from '../services/accounts/users';

export function requestMeta(c: Context<AppEnv>): RequestMeta {
  const ua = c.req.header('User-Agent');
  const ip = c.req.header('CF-Connecting-IP');
  return { requestId: c.get('requestId'), ...(ip !== undefined ? { ip } : {}), ...(ua !== undefined ? { ua } : {}) };
}

/** Origin header ∈ API_ORIGIN ∪ APP_ORIGINS. */
export function originAllowed(c: Context<AppEnv>): boolean {
  const cfg = getOriginConfig(c.env);
  const origin = c.req.header('Origin');
  return !(cfg instanceof Error) && origin !== undefined && cfg.allowed.has(origin);
}

/**
 * SDD §6.2 #1: `web` needs an allowed Origin (cookies only for real browsers on our App);
 * `web_bearer` additionally only exists in WEB_AUTH_MODE=bearer.
 */
export function assertClientAllowed(c: Context<AppEnv>, client: ClientKind): void {
  if (client === 'native') return;
  if (client === 'web_bearer' && c.env.WEB_AUTH_MODE !== 'bearer') throw new AppError('auth.errClientMismatch');
  if (!originAllowed(c)) throw new AppError('auth.errClientMismatch');
}

/** web → cookies + {access_expires_at}; native / web_bearer → tokens in the body, no cookies. */
export async function sessionResponse(c: Context<AppEnv>, s: IssuedSession, user: UserRow, status: 200 | 201 = 200): Promise<Response> {
  const me = await loadMe(c.env, user);
  const accessExpiresAt = s.accessExp * 1000;
  if (s.clientKind === 'web') {
    setWebSession(c, { access: s.accessToken, refresh: s.refreshToken, accessExp: s.accessExp, refreshExp: s.refreshExp, now: s.issuedAt });
    return c.json({ access_expires_at: accessExpiresAt, user: me }, status);
  }
  return c.json(
    {
      access_token: s.accessToken,
      refresh_token: s.refreshToken,
      expires_in: s.accessExp - s.issuedAt,
      access_expires_at: accessExpiresAt,
      user: me,
    },
    status,
  );
}
