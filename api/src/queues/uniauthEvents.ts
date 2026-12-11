/**
 * Events from UniAuth (the uniauth-events-unicou queue; UniAuth docs/02-rpc-api.md §5, docs/11-standing-sync.md §6, §7.1).
 * At-least-once and unordered. Every event about a person carries a full snapshot of their standing, so they are all applied by the
 * same version-gated function (standing.ts: applyStanding) and need no de-duplication: a repeat or an older one changes nothing.
 *   account.locked / unlocked, sanction.created / lifted, standing.changed, staff.changed, school.*  : apply the snapshot. When
 *                     UniAuth's tokenVersion rose with it (a lock, a password change), end every session here too.
 *   account.deleted : the person deleted the CycleUni account → delete it here too; one that still owns courses
 *                     cannot be deleted, so it is switched off and signed out instead (the courses need an owner decision).
 *   account.merged  : move the data like the in-app merge, then ackMerge (a refusal is acked as failed with its reason).
 *   consent.changed : the platform's current terms (ua_state), newest publishedAt wins.
 *   school.changed  : not used here yet.
 * Only account.deleted and account.merged are handled once per eventId (KV mark, 2 days; written after success, so a failure retries).
 * An event without `standing` (UniAuth running UA_STANDING=legacy, or one queued before the snapshots) keeps the old behaviour:
 * account.locked ends every session, the rest is ignored.
 */
import { eq } from 'drizzle-orm';
import { createDb, users } from '../db';
import type { Env } from '../env';
import { AppError } from '../lib/errors';
import type { UniAuthStanding } from '../lib/uniauth';
import { now } from '../lib/time';
import { deleteAccount } from '../services/accounts/deletion';
import { revokeAllForUser } from '../services/accounts/sessions';
import { applyStanding, mergeTermsCurrent, standingMode } from '../services/accounts/standing';
import { mergeFromEvent } from '../services/accounts/uniauth';
import { findUserById } from '../services/accounts/users';

/** The events that carry the person's standing (docs/11 §4). */
type StandingEventType =
  | 'account.locked'
  | 'account.unlocked'
  | 'sanction.created'
  | 'sanction.lifted'
  | 'standing.changed'
  | 'staff.changed'
  | 'school.verified'
  | 'school.verification_revoked'
  | 'school.declared'
  | 'school.student_id_decided';
const STANDING_EVENTS: ReadonlySet<string> = new Set<StandingEventType>([
  'account.locked',
  'account.unlocked',
  'sanction.created',
  'sanction.lifted',
  'standing.changed',
  'staff.changed',
  'school.verified',
  'school.verification_revoked',
  'school.declared',
  'school.student_id_decided',
]);

export type UniAuthEvent =
  | { type: 'account.deleted'; userId: string; standing?: UniAuthStanding }
  | { type: 'account.merged'; requestId: string; fromUserId: string; toUserId: string }
  | { type: 'account.locked'; userId: string; standing?: UniAuthStanding }
  | { type: Exclude<StandingEventType, 'account.locked'>; userId: string; standing?: UniAuthStanding; [key: string]: unknown }
  | { type: 'school.changed'; version: number }
  | { type: 'consent.changed'; document: string; version: string; publishedAt?: number };
export type UniAuthEventMessage = UniAuthEvent & { eventId: string; at: number };

export async function handleUniAuthEvents(batch: MessageBatch, env: Env): Promise<void> {
  for (const msg of batch.messages) {
    const event = msg.body as UniAuthEventMessage;
    const mark = `uniauth-event:${event.eventId}`;
    // Snapshots are idempotent by their version; only a deletion and a merge must not run twice.
    const once = event.type === 'account.deleted' || event.type === 'account.merged';
    try {
      if (once && (await env.UNICOU_KV.get(mark)) !== null) {
        msg.ack();
        continue;
      }
      await apply(env, event);
      if (once) await env.UNICOU_KV.put(mark, '1', { expirationTtl: 2 * 24 * 3600 });
      msg.ack();
    } catch (e) {
      console.error(
        JSON.stringify({ level: 'error', msg: 'uniauth event failed', type: event.type, err: e instanceof Error ? e.message : 'unknown' }),
      );
      msg.retry();
    }
  }
}

async function apply(env: Env, event: UniAuthEventMessage): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  switch (event.type) {
    case 'account.deleted': {
      if ((await findUserById(env, event.userId)) === null) return;
      try {
        await deleteAccount(env, event.userId, {});
      } catch (e) {
        if (!(e instanceof AppError)) throw e;
        await db.update(users).set({ isActive: false, tokenVersion: 0, updatedAt: now() }).where(eq(users.id, event.userId));
        await db.batch(revokeAllForUser(db, event.userId));
      }
      return;
    }
    case 'account.merged':
      await mergeFromEvent(env, event);
      return;
    case 'consent.changed':
      // Ordered by publishedAt (an old event cannot put an old version back). Only the two documents UniCou needs.
      if ((event.document === 'cycleuni' || event.document === 'unicou') && typeof event.publishedAt === 'number') {
        await mergeTermsCurrent(env, { [event.document]: { version: event.version, publishedAt: event.publishedAt } });
      }
      return;
    default:
      if (!STANDING_EVENTS.has(event.type)) return;
      await applySnapshot(env, event as UniAuthEventMessage & { type: StandingEventType; userId: string; standing?: UniAuthStanding });
      return;
  }
}

async function applySnapshot(env: Env, event: { type: StandingEventType; userId: string; standing?: UniAuthStanding }): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  if (event.standing === undefined) {
    // Before the snapshots: a lock ended every session, nothing else was acted on.
    if (event.type === 'account.locked') await db.batch(revokeAllForUser(db, event.userId));
    return;
  }
  const res = await applyStanding(env, event.standing, 'event');
  // UniAuth ended its sessions (lock, password change): end ours. Not for a duplicate or an old event (nothing rose).
  // UA_STANDING=legacy keeps the old rule: a lock always ends every session, because the request path does not read the mirror then.
  if (res.tokenRaised || (event.type === 'account.locked' && standingMode(env) !== 'mirror')) {
    await db.batch(revokeAllForUser(db, event.userId));
  }
}
