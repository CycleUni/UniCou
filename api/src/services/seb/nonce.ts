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
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';

/** The query parameter the token travels in. */
export const NONCE_PARAM = 'seb_nonce';
/** The response header that carries the current token (exposed to the App by CORS). */
export const H_NONCE = 'X-UniCou-Seb-Nonce';
export const NONCE_BUCKET_MS = 30_000;
const INFO = 'seb-nonce-v1';
const enc = new TextEncoder();

/** `n1.<bucket, base 36>.<MAC>`: the bucket is readable, so an expired token can be told apart from a forged one. */
async function tokenAt(env: Env, activityId: string, userId: string, bucket: number): Promise<string> {
  const mac = await hmacSign(await derivedHmacKey(requireSecret(env.SECRET_KEY), INFO), `${activityId}|${userId}|${bucket}`);
  return `n1.${bucket.toString(36)}.${toBase64Url(mac.slice(0, 18))}`;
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

/** Expired tokens older than this are not worth telling apart: no exam-only session lives longer. */
const STALE_BUCKETS = Math.ceil(POLICY.EXAM_SESSION_MAX / NONCE_BUCKET_MS);

/**
 * `ok`: this student's token of this exam from the current or the previous 30-second bucket. `stale`: theirs, but older
 * (a student who was idle for a minute): refused without a record or a budget charge, since it shows nothing. `bad`:
 * anything else (missing, forged, another student's or exam's).
 */
export async function checkNonce(env: Env, nonce: string, activityId: string, userId: string): Promise<'ok' | 'stale' | 'bad'> {
  const m = /^n1\.([0-9a-z]{1,10})\.[A-Za-z0-9_-]+$/.exec(nonce);
  if (m === null) return 'bad';
  const bucket = parseInt(m[1] as string, 36);
  const b = bucketOf(now());
  if (bucket > b || bucket < b - STALE_BUCKETS) return 'bad';
  const given = enc.encode(nonce);
  const want = enc.encode(await tokenAt(env, activityId, userId, bucket));
  if (given.length !== want.length || !timingSafeEqual(given, want)) return 'bad';
  return bucket >= b - 1 ? 'ok' : 'stale';
}
