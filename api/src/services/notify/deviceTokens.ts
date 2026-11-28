/**
 * Device tokens (C-FBK-01; SDD §8.3 device_tokens, §9.2 PUT/DELETE /me/push-tokens/{token}).
 * A token belongs to one user at a time: registering a token another account used moves it (the device
 * switched accounts). Each user keeps at most PUSH_TOKENS_PER_USER_MAX tokens (oldest dropped).
 * Tokens are bearer-like for push: never logged, never returned to other users.
 */
import { and, desc, eq, notInArray, sql } from 'drizzle-orm';
import { createDb, deviceTokens } from '../../db';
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
  const db = createDb(env.UNICOU_DB);
  await db.batch([
    db
      .insert(deviceTokens)
      .values({ token, userId, platform: input.platform, appVersion: input.app_version ?? null, createdAt: t, updatedAt: t })
      .onConflictDoUpdate({
        target: deviceTokens.token,
        set: {
          userId: sql`excluded.user_id`,
          platform: sql`excluded.platform`,
          appVersion: sql`excluded.app_version`,
          updatedAt: sql`excluded.updated_at`,
          createdAt: sql`CASE WHEN ${deviceTokens.userId} = excluded.user_id THEN ${deviceTokens.createdAt} ELSE excluded.created_at END`,
        },
      }),
    db
      .delete(deviceTokens)
      .where(
        and(
          eq(deviceTokens.userId, userId),
          notInArray(
            deviceTokens.token,
            db
              .select({ token: deviceTokens.token })
              .from(deviceTokens)
              .where(eq(deviceTokens.userId, userId))
              .orderBy(desc(deviceTokens.updatedAt), deviceTokens.token)
              .limit(POLICY.PUSH_TOKENS_PER_USER_MAX),
          ),
        ),
      ),
  ]);
  return { platform: input.platform, app_version: input.app_version ?? null, updated_at: t };
}

/** Idempotent: removing a token that is absent or belongs to someone else is a no-op. */
export async function unregisterDeviceToken(env: Env, userId: string, token: string): Promise<void> {
  await createDb(env.UNICOU_DB)
    .delete(deviceTokens)
    .where(and(eq(deviceTokens.token, token), eq(deviceTokens.userId, userId)));
}

export async function tokensOf(env: Env, userId: string): Promise<{ token: string; platform: PushPlatform }[]> {
  return createDb(env.UNICOU_DB)
    .select({ token: deviceTokens.token, platform: deviceTokens.platform })
    .from(deviceTokens)
    .where(eq(deviceTokens.userId, userId))
    .orderBy(desc(deviceTokens.updatedAt));
}

/** FCM said the token is dead (UNREGISTERED / INVALID_ARGUMENT, SDD §14.2). */
export async function deleteInvalidToken(env: Env, token: string): Promise<void> {
  await createDb(env.UNICOU_DB).delete(deviceTokens).where(eq(deviceTokens.token, token));
}
