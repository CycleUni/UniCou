/**
 * Events from UniAuth (the uniauth-events-unicou queue; UniAuth docs/02-rpc-api.md §5). At-least-once, so each eventId is
 * handled once (KV mark, 2 days); a failure retries and the mark is written only after success.
 *   account.deleted : the person deleted the CycleUni account → delete it here too. Courses they are the primary
 *                     teacher of are archived first (read-only, students keep their grades) until a platform admin
 *                     assigns a new teacher; co-teachers do not take over by themselves (SDD §22.39).
 *   account.locked  : end every session here; the next sign-in goes through UniAuth and is refused.
 *   account.merged  : move the data like the in-app merge, then ackMerge (a refusal is acked as failed with its reason).
 *   consent.changed : a new version of the CycleUni or UniCou terms → everybody is asked to accept again.
 *   school.changed  : fetch what changed in the shared school registry (SDD §22.42).
 */
import { createDb } from '../db';
import type { Env } from '../env';
import { deleteAccount } from '../services/accounts/deletion';
import { revokeAllForUser } from '../services/accounts/sessions';
import { recordTermsVersion } from '../services/accounts/termsVersion';
import { mergeFromEvent, uniauthEnabled } from '../services/accounts/uniauth';
import { findUserById } from '../services/accounts/users';
import { archiveCoursesOfDeletedTeacher } from '../services/courses/lifecycle';
import { syncSchoolRegistry } from '../services/schools/registry';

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
      await archiveCoursesOfDeletedTeacher(env, event.userId);
      await deleteAccount(env, event.userId, {}, { ownedCoursesArchived: true });
      return;
    }
    case 'account.locked':
      await db.batch(revokeAllForUser(db, event.userId));
      return;
    case 'account.merged':
      await mergeFromEvent(env, event);
      return;
    case 'consent.changed':
      await recordTermsVersion(env, event.document, event.version);
      return;
    case 'school.changed':
      if (uniauthEnabled(env)) await syncSchoolRegistry(env, { announced: event.version });
      return;
    default:
      return;
  }
}
