/**
 * Home live presence (SDD §22.10): who may have a Home socket open, so CourseLive nudges only their UserLive.
 * A socket lives at most POLICY.LIVE_CONN_MAX_AGE; the mark is renewed only once it is past half of that, so a
 * reconnecting App writes about once an hour, not on every reconnect. A socket closed early leaves the mark until it
 * runs out: those nudges reach an empty UserLive, which is harmless.
 */
import { and, eq, isNull, lt, or } from 'drizzle-orm';
import { createDb, users } from '../../db';
import { userLiveName } from '../../durable-objects/live/UserLive';
import type { Env } from '../../env';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';

export async function markHomeLive(env: Env, userId: string, homeLiveUntil: number | null = null): Promise<void> {
  const t = now();
  // The dial's own account read already shows the mark is fresh enough: no statement to find that out again.
  if (homeLiveUntil !== null && homeLiveUntil >= t + POLICY.LIVE_CONN_MAX_AGE / 2) return;
  const until = t + POLICY.LIVE_CONN_MAX_AGE;
  try {
    await createDb(env.UNICOU_DB)
      .update(users)
      .set({ homeLiveUntil: until })
      .where(and(eq(users.id, userId), or(isNull(users.homeLiveUntil), lt(users.homeLiveUntil, t + POLICY.LIVE_CONN_MAX_AGE / 2))));
  } catch (e) {
    // Without the mark Home still refreshes on its own (pull, focus); a nudge is only a shortcut.
    console.warn(JSON.stringify({ level: 'warn', msg: 'home presence mark failed', err: String(e) }));
  }
}

/** Kick the user's UserLive sockets only when `homeLiveUntil` indicates one may be open (0 DO calls otherwise). */
export async function kickUserLiveIfOpen(
  env: Env,
  userId: string,
  homeLiveUntil: number | null | undefined,
  code: 4001 | 4003 = 4003,
): Promise<void> {
  if ((homeLiveUntil ?? 0) <= now()) return;
  try {
    await env.UNICOU_USER_LIVE.get(env.UNICOU_USER_LIVE.idFromName(userLiveName(userId))).kick(code);
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'home presence kick failed', err: String(e) }));
  }
}
