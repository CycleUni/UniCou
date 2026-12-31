/** Route-layer helpers (no SQL here; routes only shape requests/responses). */
import type { Context } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { getOriginConfig, isAllowedOrigin } from '../lib/origins';
import { setWebSession } from '../lib/session';
import type { RequestMeta } from '../services/admin/audit';
import type { RelyingParty } from '../services/accounts/passkeys';
import type { ClientKind, IssuedSession } from '../services/accounts/sessions';
import { examSessionJson } from '../services/seb/examScope';
import { loadMe, type Me, type UserRow } from '../services/accounts/users';

export function requestMeta(c: Context<AppEnv>): RequestMeta {
  const ua = c.req.header('User-Agent');
  const ip = c.req.header('CF-Connecting-IP');
  return { ...(ip !== undefined ? { ip } : {}), ...(ua !== undefined ? { ua } : {}) };
}

/** The local relying party: the page's origin — the Origin header when it is allowed (the Admin dev server), else this request's own. */
export function relyingParty(c: Context<AppEnv>): RelyingParty {
  const header = c.req.header('Origin');
  const origin = header && originAllowed(c) ? header : new URL(c.req.url).origin;
  return { rpID: new URL(origin).hostname, origin };
}

/** Origin header ∈ {the Worker's own origin} ∪ APP_ORIGINS. */
export function originAllowed(c: Context<AppEnv>): boolean {
  const cfg = getOriginConfig(c.env);
  return !(cfg instanceof Error) && isAllowedOrigin(c.req.header('Origin'), c.req.raw, cfg);
}

/** SDD §6.2 #1: `web` needs an allowed Origin (cookies only for real browsers on our App). */
export function assertClientAllowed(c: Context<AppEnv>, client: ClientKind): void {
  if (client === 'native') return;
  if (!originAllowed(c)) throw new AppError('auth.errClientMismatch');
}

/** web → cookies + {access_expires_at}; native → tokens in the body, no cookies. [account]: the row, or the profile when it was read already. */
export async function sessionResponse(
  c: Context<AppEnv>,
  s: IssuedSession,
  account: UserRow | Me,
  status: 200 | 201 = 200,
): Promise<Response> {
  const profile = 'terms' in account ? account : await loadMe(c.env, account);
  const me = s.exam === null ? profile : { ...profile, exam_session: examSessionJson(s.exam) };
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
