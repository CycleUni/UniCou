/**
 * Events from UniAuth (the uniauth-events-unicou queue; UniAuth docs/02-rpc-api.md §5). At-least-once, so each eventId is
 * handled once (KV mark, 2 days); a failure retries and the mark is written only after success.
 *   account.deleted : the person deleted the CycleUni account → delete it here too; one that still owns courses
 *                     cannot be deleted, so it is switched off and signed out instead (the courses need an owner decision).
 *   account.locked  : end every session here; the next sign-in goes through UniAuth and is refused.
 *   account.merged  : UniCou cannot move data between two accounts yet → say so, UniAuth then keeps both.
 *   school.changed / consent.changed : not used here yet.
 */
import { eq } from 'drizzle-orm';
import { createDb, users } from '../db';
import type { Env } from '../env';
import { AppError } from '../lib/errors';
import { now } from '../lib/time';
import { deleteAccount } from '../services/accounts/deletion';
import { revokeAllForUser } from '../services/accounts/sessions';
import { findUserById } from '../services/accounts/users';

export type UniAuthEvent =
  | { type: 'account.deleted'; userId: string }
  | { type: 'account.merged'; requestId: string; fromUserId: string; toUserId: string }
  | { type: 'account.locked'; userId: string }
  | { type: 'school.changed'; version: number }
  | { type: 'consent.changed'; document: string; version: string };
export type UniAuthEventMessage = UniAuthEvent & { eventId: string; at: number };

export async function handleUniAuthEvents(batch: MessageBatch, env: Env): Promise<void> {
  for (const msg of batch.messages) {
    const event = msg.body as UniAuthEventMessage;
    const mark = `uniauth-event:${event.eventId}`;
    try {
      if ((await env.UNICOU_KV.get(mark)) !== null) {
        msg.ack();
        continue;
      }
      await apply(env, event);
      await env.UNICOU_KV.put(mark, '1', { expirationTtl: 2 * 24 * 3600 });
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
    case 'account.locked':
      await db.batch(revokeAllForUser(db, event.userId));
      return;
    case 'account.merged':
      await env.UNICOU_AUTH.ackMerge({ requestId: event.requestId, ok: false, reason: 'unicou does not merge accounts yet' });
      return;
    default:
      return;
  }
}
