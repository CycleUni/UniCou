/**
 * One-time nonces for exams with `strict_nonce` (docs/05-seb-api.md §2.7). SEB's hashes are fixed for one URL, so a
 * header copied once can be replayed for the whole exam. With this setting on, each protected request carries a fresh
 * nonce issued to that student for that activity, inside the URL that SEB hashes: the request URL's query for SEB's
 * own headers, the page URL for the JavaScript API. A nonce works once and for a few minutes.
 *
 * This stops fixed and replayed headers. It does not stop a student who knows their file's Config Key and computes
 * the hash for each fresh URL themselves; nothing on the server can.
 */
import { and, eq, isNull, gt, lt } from 'drizzle-orm';
import type { Env } from '../../env';
import { sebDb, sebNonces } from '../../db/seb';
import { toBase64Url } from '../../lib/crypto';
import { now } from '../../lib/time';

/** The query parameter the nonce travels in. */
export const NONCE_PARAM = 'seb_nonce';
export const NONCE_TTL_MS = 3 * 60_000;

export async function issueNonce(env: Env, activityId: string, userId: string): Promise<{ nonce: string; expires_in: number }> {
  const at = now();
  const id = `n1.${toBase64Url(crypto.getRandomValues(new Uint8Array(18)))}`;
  const db = sebDb(env.UNICOU_DB);
  await db.batch([
    db.delete(sebNonces).where(and(eq(sebNonces.activityId, activityId), eq(sebNonces.userId, userId), lt(sebNonces.expiresAt, at))),
    db.insert(sebNonces).values({ id, activityId, userId, expiresAt: at + NONCE_TTL_MS }),
  ]);
  return { nonce: id, expires_in: NONCE_TTL_MS / 1000 };
}

/** The nonce a URL carries in its query, if any. */
export function nonceIn(url: string): string | null {
  try {
    return new URL(url).searchParams.get(NONCE_PARAM);
  } catch {
    return null;
  }
}

/** Uses the nonce up: true only for this student's unused, unexpired nonce of this activity, and only once. */
export async function useNonce(env: Env, nonce: string, activityId: string, userId: string): Promise<boolean> {
  const at = now();
  const rows = await sebDb(env.UNICOU_DB)
    .update(sebNonces)
    .set({ usedAt: at })
    .where(
      and(
        eq(sebNonces.id, nonce),
        eq(sebNonces.activityId, activityId),
        eq(sebNonces.userId, userId),
        isNull(sebNonces.usedAt),
        gt(sebNonces.expiresAt, at),
      ),
    )
    .returning({ id: sebNonces.id });
  return rows.length === 1;
}
