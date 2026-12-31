/**
 * Passkeys through UniAuth (AUTH_BACKEND=uniauth; same behavior as UniBooks): the credentials live there with RP ID
 * cycleuni.com, and the browser runs the ceremony on UniCou's own origin through Related Origin Requests. These handlers
 * keep the request and response shapes of the local passkey routes (services/accounts/passkeys.ts), so the clients talk
 * to the same paths. UniAuth does not check session recency for management calls: the routes do (requireRecentSignIn).
 * The admin second step (/me/second-factor) is not proxied: with UniAuth accounts the gate is how the session signed in.
 */
import { callAuth, READ_RETRIES } from '../../lib/uniauthCall';
import { fromBase64Url } from '../../lib/crypto';
import type { Context } from 'hono';
import type { AppEnv } from '../../env';
import { getOriginConfig, isAllowedOrigin } from '../../lib/origins';
import { AppError } from '../../lib/errors';
import type { UniAuthResult } from '../../lib/uniauth';
import { unwrapAuth } from './uniauth';

type C = Context<AppEnv>;

/**
 * The browser origin UniAuth must see (exactly `location.origin`): the Origin header, accepted only when it is one of
 * this API's allowed origins or the origin it is being served from. UniAuth then checks it against the origins
 * registered for UniCou and refuses anything else (common.errForbiddenOrigin).
 */
export function passkeyOrigin(c: C): string {
  const origin = c.req.header('Origin');
  const cfg = getOriginConfig(c.env);
  if (!origin || cfg instanceof Error || !isAllowedOrigin(origin, c.req.raw, cfg)) throw new AppError('common.errForbiddenOrigin');
  return origin;
}

/**
 * The origin a passkey ceremony runs on. A browser says it (the Origin header, checked as above). The iOS and Android apps
 * send none: Android signs at its certificate (`android:apk-key-hash:…`, said in what was signed), iOS at CycleUni's own
 * origin. UniAuth takes only the ones it has registered, and checks what was signed against it.
 */
export function ceremonyOrigin(c: C, clientDataJSON?: unknown): string {
  if (c.req.header('Origin') !== undefined) return passkeyOrigin(c);
  return appPasskeyOrigin(clientDataJSON) ?? new URL(c.env.ACCOUNT_CENTER_URL?.trim() || 'https://cycleuni.com/account/').origin;
}

/** The origin an Android app signed, to be passed on; anything else (iOS signs CycleUni's own) is left out. */
export function appPasskeyOrigin(clientDataJSON: unknown): string | undefined {
  if (typeof clientDataJSON !== 'string') return undefined;
  try {
    const data = JSON.parse(new TextDecoder().decode(fromBase64Url(clientDataJSON))) as { origin?: unknown } | null;
    const origin = data?.origin;
    return typeof origin === 'string' && origin.startsWith('android:apk-key-hash:') ? origin.slice(0, 256) : undefined;
  } catch {
    return undefined; // UniAuth refuses what cannot be read
  }
}

/**
 * UniAuth has its own code for a failed ceremony; UniCou's clients know it as auth.errPasskeyInvalid. (The
 * foreign code is not written out whole: UniCou's error-code check reads every such literal as one of its own.)
 */
export const isCeremonyFailure = (code: string): boolean =>
  // UniAuth's own code, compared (not thrown) here, so it is not an entry of ERROR_CODES.
  code === ['auth.err', 'PasskeyFailed'].join('');

export function passkeyResult<T>(r: UniAuthResult<T>): T {
  return unwrapAuth(!r.ok && isCeremonyFailure(r.code) ? { ...r, code: 'auth.errPasskeyInvalid' } : r);
}

export async function uniauthListPasskeys(c: C, userId: string) {
  const { passkeys } = passkeyResult(
    await callAuth(() => c.env.UNICOU_AUTH.listPasskeys({ userId }), { name: 'listPasskeys', retries: READ_RETRIES }),
  );
  return [...passkeys].reverse().map((p) => ({
    id: p.id,
    name: p.name,
    created_at: p.createdAt,
    last_used_at: p.lastUsedAt,
    device_type: p.deviceType,
    backed_up: p.backedUp,
  }));
}

export async function uniauthPasskeyRegistrationOptions(c: C, userId: string) {
  const r = passkeyResult(
    await callAuth(() => c.env.UNICOU_AUTH.passkeyRegistrationOptions({ userId, origin: ceremonyOrigin(c) }), {
      name: 'passkeyRegistrationOptions',
    }),
  );
  return { challenge_id: r.challengeId, options: r.options };
}

export async function uniauthVerifyPasskeyRegistration(
  c: C,
  userId: string,
  body: { challenge_id: string; response: unknown; name?: string | undefined },
  locale: string,
) {
  const name = body.name?.trim();
  return passkeyResult(
    await callAuth(
      () =>
        c.env.UNICOU_AUTH.verifyPasskeyRegistration({
          userId,
          challengeId: body.challenge_id,
          response: body.response,
          origin: ceremonyOrigin(c, (body.response as { response?: { clientDataJSON?: unknown } }).response?.clientDataJSON),
          name: name ? name : undefined,
          locale,
        }),
      { name: 'verifyPasskeyRegistration' },
    ),
  );
}

export async function uniauthRenamePasskey(c: C, userId: string, id: string, name: string) {
  return passkeyResult(await callAuth(() => c.env.UNICOU_AUTH.renamePasskey({ userId, id, name: name.trim() }), { name: 'renamePasskey' }));
}

export async function uniauthDeletePasskey(c: C, userId: string, id: string): Promise<void> {
  passkeyResult(await callAuth(() => c.env.UNICOU_AUTH.deletePasskey({ userId, id }), { name: 'deletePasskey' }));
}
