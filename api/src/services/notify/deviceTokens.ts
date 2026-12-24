/**
 * Device tokens (C-FBK-01; SDD §8.3 device_tokens, §9.2 PUT/DELETE /me/push-tokens/{token}).
 * A token belongs to one user at a time: registering a token another account used moves it (the device
 * switched accounts). Each user keeps at most PUSH_TOKENS_PER_USER_MAX tokens (oldest dropped).
 * Tokens are bearer-like for push: never logged, never returned to other users.
 * Cleanup (docs/runbook-push.md §7): FCM's "dead token" answers delete at send time; signing out everywhere, an
 * account lock, a ban or deactivation, unbinding the password and account deletion delete a user's devices at once;
 * the daily cleanup drops devices whose app has not registered again for PUSH_TOKEN_STALE.
 */
import { and, desc, eq, inArray, isNull, notInArray, sql } from 'drizzle-orm';
import { createDb, deviceTokens, userNotificationPrefs, users, type Database, runBatch } from '../../db';
import { read, type Read } from '../../db/read';
import type { Env } from '../../env';
import { POLICY } from '../../lib/policy';
import { DAY, now } from '../../lib/time';

export type PushPlatform = 'ios' | 'android' | 'web';

/** A registration as new as this is not written again when nothing about it changed (PUSH_TOKEN_STALE is 60 days). */
const FRESH = DAY;

export interface KnownDevice {
  /** This user's own registration of the token, if any. */
  mine: { platform: PushPlatform; app_version: string | null; updated_at: number } | undefined;
  /** How many other devices the user has. */
  others: number;
}

/** What registering [token] needs to know; rides the sign-in check (routes/pushTokens.ts). */
export function knownDeviceRead(db: Database, userId: string, token: string): Read<KnownDevice> {
  const devices = db
    .select({
      token: deviceTokens.token,
      platform: deviceTokens.platform,
      app_version: deviceTokens.appVersion,
      updated_at: deviceTokens.updatedAt,
    })
    .from(deviceTokens)
    .where(eq(deviceTokens.userId, userId));
  return read([devices], ([rows]) => {
    const own = rows.find((d) => d.token === token);
    return {
      mine: own && { platform: own.platform, app_version: own.app_version, updated_at: own.updated_at },
      others: rows.length - (own === undefined ? 0 : 1),
    };
  });
}

export async function registerDeviceToken(
  env: Env,
  userId: string,
  token: string,
  input: { platform: PushPlatform; app_version?: string | undefined },
  known: KnownDevice,
): Promise<{ platform: PushPlatform; app_version: string | null; updated_at: number }> {
  const t = now();
  const { mine } = known;
  const appVersion = input.app_version ?? null;
  if (mine?.platform === input.platform && mine.app_version === appVersion && t - mine.updated_at < FRESH) return mine;
  const db = createDb(env.UNICOU_DB);
  const upsert = db
    .insert(deviceTokens)
    .values({ token, userId, platform: input.platform, appVersion, createdAt: t, updatedAt: t })
    .onConflictDoUpdate({
      target: deviceTokens.token,
      set: {
        userId: sql`excluded.user_id`,
        platform: sql`excluded.platform`,
        appVersion: sql`excluded.app_version`,
        updatedAt: sql`excluded.updated_at`,
        createdAt: sql`CASE WHEN ${deviceTokens.userId} = excluded.user_id THEN ${deviceTokens.createdAt} ELSE excluded.created_at END`,
      },
    });
  // Only a user at the limit has an old device to drop, which must see the new row: a statement of its own.
  const overLimit = db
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
    );
  await runBatch(db, known.others < POLICY.PUSH_TOKENS_PER_USER_MAX ? [upsert] : [upsert, overLimit]);
  return { platform: input.platform, app_version: appVersion, updated_at: t };
}

/** Idempotent: removing a token that is absent or belongs to someone else is a no-op. */
export async function unregisterDeviceToken(env: Env, userId: string, token: string): Promise<void> {
  await createDb(env.UNICOU_DB)
    .delete(deviceTokens)
    .where(and(eq(deviceTokens.token, token), eq(deviceTokens.userId, userId)));
}

/**
 * The devices of `userIds` that may still be sent to: the account is active, not banned and not deleted. One query for a
 * whole `deliver` message; `prefs` lets the consumer re-check the user's switches at send time.
 */
export function sendableTokensStmt(db: Database, userIds: readonly string[]) {
  return db
    .select({
      token: deviceTokens.token,
      user_id: deviceTokens.userId,
      prefs: users.notifyPrefsJson,
      // Notification-center push switch (migration 0011); null = no row = on.
      push_enabled: userNotificationPrefs.pushEnabled,
    })
    .from(deviceTokens)
    .innerJoin(users, eq(users.id, deviceTokens.userId))
    .leftJoin(userNotificationPrefs, eq(userNotificationPrefs.userId, deviceTokens.userId))
    .where(
      and(
        inArray(deviceTokens.userId, [...new Set(userIds)]),
        isNull(users.deletedAt),
        eq(users.isActive, true),
        eq(users.isBanned, false),
      ),
    )
    .orderBy(desc(deviceTokens.updatedAt));
}

/** FCM said these tokens are dead (UNREGISTERED / INVALID_ARGUMENT / SENDER_ID_MISMATCH, SDD §14.2): one statement. */
export async function deleteInvalidTokens(db: Database, tokens: readonly string[]): Promise<void> {
  if (tokens.length === 0) return;
  await db.delete(deviceTokens).where(inArray(deviceTokens.token, [...new Set(tokens)]));
}

/** Every device of a user (for db.batch): sign-out everywhere, a lock, a ban, a deactivation. */
export function deleteUserTokens(db: Database, userId: string) {
  return db.delete(deviceTokens).where(eq(deviceTokens.userId, userId));
}
