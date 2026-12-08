/**
 * The download token inside a `sebs://` link: `sc1.<activity>.<user>.<expiry ms>.<mac>`. SEB fetches the settings
 * without the student's cookies, so the link itself carries the right to download that one file for a few minutes.
 */
import type { Env } from '../../env';
import { derivedHmacKey, fromBase64Url, hmacSign, requireSecret, timingSafeEqual, toBase64Url } from '../../lib/crypto';

const INFO = 'seb-config-v1';
export const TOKEN_TTL_MS = 10 * 60_000;

async function mac(env: Env, activityId: string, userId: string, exp: number): Promise<string> {
  return toBase64Url(await hmacSign(await derivedHmacKey(requireSecret(env.SECRET_KEY), INFO), `${activityId}.${userId}.${exp}`));
}

export async function issueToken(env: Env, activityId: string, userId: string, at: number): Promise<string> {
  const exp = at + TOKEN_TTL_MS;
  return `sc1.${activityId}.${userId}.${exp}.${await mac(env, activityId, userId, exp)}`;
}

export async function readToken(env: Env, token: string, at: number): Promise<{ activityId: string; userId: string } | null> {
  const [v, activityId, userId, expText, tag] = token.split('.');
  const exp = Number(expText);
  if (v !== 'sc1' || !activityId || !userId || !tag || token.split('.').length !== 5 || !Number.isFinite(exp) || exp < at) return null;
  try {
    const want = fromBase64Url(await mac(env, activityId, userId, exp));
    return timingSafeEqual(fromBase64Url(tag), want) ? { activityId, userId } : null;
  } catch {
    return null;
  }
}
