/**
 * Short-lived nonces for exams with `strict_nonce` (docs/05-seb-api.md §2.7). SEB's hashes are fixed for one URL, so a
 * header copied once can be replayed for the whole exam. With this setting on, each protected request carries a recent
 * token inside the URL that SEB hashes: the request URL's query for SEB's own headers, the page URL for the JavaScript
 * API.
 *
 * The token is stateless: HMAC(SECRET_KEY, activity | student | 30-second bucket), and the current and the previous
 * bucket are accepted. Nothing is stored and nothing extra is fetched: the server hands the current token out in a
 * response header (H_NONCE) on every protected answer (refusals included) and on `GET …/seb/status`, and the App puts
 * the latest one in its next request. The trade-off: within about 60 seconds the same token (and so a copied header)
 * can be used again; after that it no longer works. It is bound to the student and the exam.
 *
 * This stops fixed and long-replayed headers. It does not stop a student who knows their file's Config Key and
 * computes the hash for each fresh URL themselves; nothing on the server can.
 */
import type { Env } from '../../env';
import { derivedHmacKey, hmacSign, requireSecret, timingSafeEqual, toBase64Url } from '../../lib/crypto';
import { now } from '../../lib/time';

/** The query parameter the token travels in. */
export const NONCE_PARAM = 'seb_nonce';
/** The response header that carries the current token (exposed to the App by CORS). */
export const H_NONCE = 'X-UniCou-Seb-Nonce';
export const NONCE_BUCKET_MS = 30_000;
const INFO = 'seb-nonce-v2';
const enc = new TextEncoder();

async function tokenAt(env: Env, activityId: string, userId: string, bucket: number): Promise<string> {
  const mac = await hmacSign(await derivedHmacKey(requireSecret(env.SECRET_KEY), INFO), `${activityId}|${userId}|${bucket}`);
  return `n2.${toBase64Url(mac.slice(0, 18))}`;
}

const bucketOf = (t: number) => Math.floor(t / NONCE_BUCKET_MS);

/** The token for this student and exam now. */
export const currentNonce = (env: Env, activityId: string, userId: string): Promise<string> =>
  tokenAt(env, activityId, userId, bucketOf(now()));

/** The token a URL carries in its query, if any. */
export function nonceIn(url: string): string | null {
  try {
    return new URL(url).searchParams.get(NONCE_PARAM);
  } catch {
    return null;
  }
}

/** True for this student's token of this exam from the current or the previous 30-second bucket. */
export async function nonceValid(env: Env, nonce: string, activityId: string, userId: string): Promise<boolean> {
  const b = bucketOf(now());
  const given = enc.encode(nonce);
  for (const bucket of [b, b - 1]) {
    const want = enc.encode(await tokenAt(env, activityId, userId, bucket));
    if (given.length === want.length && timingSafeEqual(given, want)) return true;
  }
  return false;
}
