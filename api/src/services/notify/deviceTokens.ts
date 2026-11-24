/**
 * Device tokens (C-FBK-01; SDD §8.3 device_tokens, §9.2 PUT/DELETE /me/push-tokens/{token}).
 * A token belongs to one user at a time: registering a token another account used moves it (the device
 * switched accounts). Each user keeps at most PUSH_TOKENS_PER_USER_MAX tokens (oldest dropped).
 * Tokens are bearer-like for push: never logged, never returned to other users.
 */
import type { Env } from '../../env';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';

export type PushPlatform = 'ios' | 'android';

export async function registerDeviceToken(
  env: Env,
  userId: string,
  token: string,
  input: { platform: PushPlatform; app_version?: string | undefined },
): Promise<{ platform: PushPlatform; app_version: string | null; updated_at: number }> {
  const t = now();
  await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO device_tokens (token, user_id, platform, app_version, created_at, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?5)
       ON CONFLICT (token) DO UPDATE SET user_id = excluded.user_id, platform = excluded.platform, app_version = excluded.app_version,
         updated_at = excluded.updated_at,
         created_at = CASE WHEN device_tokens.user_id = excluded.user_id THEN device_tokens.created_at ELSE excluded.created_at END`,
    ).bind(token, userId, input.platform, input.app_version ?? null, t),
    env.DB.prepare(
      `DELETE FROM device_tokens WHERE user_id = ?1 AND token NOT IN
         (SELECT token FROM device_tokens WHERE user_id = ?1 ORDER BY updated_at DESC, token LIMIT ?2)`,
    ).bind(userId, POLICY.PUSH_TOKENS_PER_USER_MAX),
  ]);
  return { platform: input.platform, app_version: input.app_version ?? null, updated_at: t };
}

/** Idempotent: removing a token that is absent or belongs to someone else is a no-op. */
export async function unregisterDeviceToken(env: Env, userId: string, token: string): Promise<void> {
  await env.DB.prepare(`DELETE FROM device_tokens WHERE token = ? AND user_id = ?`).bind(token, userId).run();
}

export async function tokensOf(env: Env, userId: string): Promise<{ token: string; platform: PushPlatform }[]> {
  const { results } = await env.DB.prepare(`SELECT token, platform FROM device_tokens WHERE user_id = ? ORDER BY updated_at DESC`)
    .bind(userId)
    .all<{ token: string; platform: PushPlatform }>();
  return results;
}

/** FCM said the token is dead (UNREGISTERED / INVALID_ARGUMENT, SDD §14.2). */
export async function deleteInvalidToken(env: Env, token: string): Promise<void> {
  await env.DB.prepare(`DELETE FROM device_tokens WHERE token = ?`).bind(token).run();
}
