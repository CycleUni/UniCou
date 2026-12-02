/**
 * Single-use link tokens (SDD §7 #9, 承襲): only SHA-256 is stored; consumption is a conditional UPDATE
 * so a token works exactly once, even under concurrent requests. Issuing a new token for a purpose
 * retires the user's earlier unconsumed tokens of that purpose (only the latest e-mail link works).
 */
import { and, eq, gt, isNull } from 'drizzle-orm';
import { createDb, oneTimeTokens } from '../../db';
import type { Env } from '../../env';
import { randomToken, sha256Hex } from '../../lib/crypto';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';

export type OneTimePurpose = 'activate' | 'verify_email' | 'reset_password';

export async function issueOneTimeToken(env: Env, userId: string, purpose: OneTimePurpose, ttlMs: number): Promise<string> {
  const raw = randomToken(32);
  const t = now();
  const tokenHash = await sha256Hex(raw);
  const db = createDb(env.UNICOU_DB);
  await db.batch([
    db
      .update(oneTimeTokens)
      .set({ consumedAt: t })
      .where(and(eq(oneTimeTokens.userId, userId), eq(oneTimeTokens.purpose, purpose), isNull(oneTimeTokens.consumedAt))),
    db.insert(oneTimeTokens).values({ id: uuidv7(), userId, purpose, tokenHash, expiresAt: t + ttlMs, createdAt: t }),
  ]);
  return raw;
}

/** Returns the user id when the token was valid and is now consumed; null otherwise. */
export async function consumeOneTimeToken(env: Env, raw: string, purpose: OneTimePurpose): Promise<string | null> {
  if (raw.length < 20 || raw.length > 200) return null;
  const t = now();
  const tokenHash = await sha256Hex(raw);
  // Conditional UPDATE … RETURNING: only the request that flips consumed_at gets a row back.
  const [row] = await createDb(env.UNICOU_DB)
    .update(oneTimeTokens)
    .set({ consumedAt: t })
    .where(
      and(
        eq(oneTimeTokens.tokenHash, tokenHash),
        eq(oneTimeTokens.purpose, purpose),
        isNull(oneTimeTokens.consumedAt),
        gt(oneTimeTokens.expiresAt, t),
      ),
    )
    .returning({ user_id: oneTimeTokens.userId });
  return row?.user_id ?? null;
}

/**
 * Read-then-consume (UniBooks' oneTimeTokens): the user a still-valid token belongs to, without using it up, so a
 * request that then fails validation (a weak password) leaves the e-mail link working.
 */
export async function peekOneTimeToken(
  env: Env,
  raw: string,
  purpose: OneTimePurpose,
): Promise<{ userId: string; tokenHash: string } | null> {
  if (raw.length < 20 || raw.length > 200) return null;
  const t = now();
  const tokenHash = await sha256Hex(raw);
  const [row] = await createDb(env.UNICOU_DB)
    .select({ user_id: oneTimeTokens.userId })
    .from(oneTimeTokens)
    .where(
      and(
        eq(oneTimeTokens.tokenHash, tokenHash),
        eq(oneTimeTokens.purpose, purpose),
        isNull(oneTimeTokens.consumedAt),
        gt(oneTimeTokens.expiresAt, t),
      ),
    )
    .limit(1);
  return row ? { userId: row.user_id, tokenHash } : null;
}

/**
 * The consuming UPDATE for a db.batch, so the token is spent in the same transaction as the work it authorises:
 * a later write failing rolls the consumption back. Check its RETURNING row: none = someone else used it first.
 */
export function consumeTokenQuery(db: ReturnType<typeof createDb>, tokenHash: string, purpose: OneTimePurpose, at: number) {
  return db
    .update(oneTimeTokens)
    .set({ consumedAt: at })
    .where(
      and(
        eq(oneTimeTokens.tokenHash, tokenHash),
        eq(oneTimeTokens.purpose, purpose),
        isNull(oneTimeTokens.consumedAt),
        gt(oneTimeTokens.expiresAt, at),
      ),
    )
    .returning({ user_id: oneTimeTokens.userId });
}
