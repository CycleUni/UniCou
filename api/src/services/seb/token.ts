/**
 * The download token inside a `sebs://` link: `sc2.<activity>.<user>.<login>.<expiry ms>.<mac>`. SEB fetches the
 * settings without the student's cookies, so the link itself carries the right to download that one file for a few
 * minutes. `<login>` is the one-time sign-in the file's start URL carries (login.ts), or `-` for none.
 */
import type { Env } from '../../env';
import { derivedHmacKey, fromBase64Url, hmacSign, requireSecret, timingSafeEqual, toBase64Url } from '../../lib/crypto';

const INFO = 'seb-config-v1';
export const TOKEN_TTL_MS = 10 * 60_000;

async function mac(env: Env, activityId: string, userId: string, login: string, exp: number): Promise<string> {
  return toBase64Url(
    await hmacSign(await derivedHmacKey(requireSecret(env.SECRET_KEY), INFO), `sc2.${activityId}.${userId}.${login}.${exp}`),
  );
}

export async function issueToken(env: Env, activityId: string, userId: string, loginId: string | null, at: number): Promise<string> {
  const exp = at + TOKEN_TTL_MS;
  const login = loginId ?? '-';
  return `sc2.${activityId}.${userId}.${login}.${exp}.${await mac(env, activityId, userId, login, exp)}`;
}

export async function readToken(
  env: Env,
  token: string,
  at: number,
): Promise<{ activityId: string; userId: string; loginId: string | null } | null> {
  const parts = token.split('.');
  const [v, activityId, userId, login, expText, tag] = parts;
  const exp = Number(expText);
  if (v !== 'sc2' || parts.length !== 6 || !activityId || !userId || !login || !tag || !Number.isFinite(exp) || exp < at) return null;
  try {
    const want = fromBase64Url(await mac(env, activityId, userId, login, exp));
    return timingSafeEqual(fromBase64Url(tag), want) ? { activityId, userId, loginId: login === '-' ? null : login } : null;
  } catch {
    return null;
  }
}
