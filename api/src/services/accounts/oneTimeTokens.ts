/**
 * Single-use link tokens (SDD §7 #9, 承襲): only SHA-256 is stored; consumption is a conditional UPDATE
 * so a token works exactly once, even under concurrent requests. Issuing a new token for a purpose
 * retires the user's earlier unconsumed tokens of that purpose (only the latest e-mail link works).
 */
import type { Env } from '../../env';
import { randomToken, sha256Hex } from '../../lib/crypto';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';

export type OneTimePurpose = 'activate' | 'verify_email' | 'reset_password';

export async function issueOneTimeToken(env: Env, userId: string, purpose: OneTimePurpose, ttlMs: number): Promise<string> {
  const raw = randomToken(32);
  const t = now();
  await env.DB.batch([
    env.DB.prepare(`UPDATE one_time_tokens SET consumed_at = ? WHERE user_id = ? AND purpose = ? AND consumed_at IS NULL`).bind(
      t,
      userId,
      purpose,
    ),
    env.DB.prepare(`INSERT INTO one_time_tokens (id, user_id, purpose, token_hash, expires_at, created_at) VALUES (?, ?, ?, ?, ?, ?)`).bind(
      uuidv7(),
      userId,
      purpose,
      await sha256Hex(raw),
      t + ttlMs,
      t,
    ),
  ]);
  return raw;
}

/** Returns the user id when the token was valid and is now consumed; null otherwise. */
export async function consumeOneTimeToken(env: Env, raw: string, purpose: OneTimePurpose): Promise<string | null> {
  if (raw.length < 20 || raw.length > 200) return null;
  const t = now();
  const row = await env.DB.prepare(
    `UPDATE one_time_tokens SET consumed_at = ? WHERE token_hash = ? AND purpose = ? AND consumed_at IS NULL AND expires_at > ? RETURNING user_id`,
  )
    .bind(t, await sha256Hex(raw), purpose, t)
    .first<{ user_id: string }>();
  return row?.user_id ?? null;
}
