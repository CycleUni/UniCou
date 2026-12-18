/**
 * Events from UniAuth (the uniauth-events-unicou queue; UniAuth docs/02-rpc-api.md §5). At-least-once, so each eventId is
 * handled once (queue_dedupe, SDD §14.3); a failure retries and the mark is written only after success.
 *   account.deleted : the person deleted the CycleUni account → delete it here too. Courses they are the primary
 *                     teacher of are archived first (read-only, students keep their grades) until a platform admin
 *                     assigns a new teacher; co-teachers do not take over by themselves (SDD §22.39).
 *   account.locked  : end every session here; the next sign-in goes through UniAuth and is refused.
 *   account.merged  : move the data like the in-app merge, then ackMerge (a refusal is acked as failed with its reason).
 *   consent.changed : a new version of the CycleUni or UniCou terms → everybody is asked to accept again.
 *   school.changed  : fetch what changed in the shared school registry (SDD §22.42).
 */
import { z } from 'zod';
import { createDb, runBatch } from '../db';
import type { Env } from '../env';
import { log } from '../lib/log';
import { writeQueueMetric } from '../lib/metrics';
import { captureError } from '../lib/sentry';
import { processOnce } from './dedupe';
import { deleteAccount } from '../services/accounts/deletion';
import { revokeAllForUser } from '../services/accounts/sessions';
import { recordTermsVersion } from '../services/accounts/termsVersion';
import { mergeFromEvent, uniauthEnabled } from '../services/accounts/uniauth';
import { findUserById } from '../services/accounts/users';
import { archiveCoursesOfDeletedTeacher } from '../services/courses/lifecycle';
import { syncSchoolRegistry } from '../services/schools/registry';
import { backoffSeconds } from '../services/notify/push';

const envelope = { eventId: z.string().min(1).max(200), at: z.number() };
const id = z.string().min(1).max(200);

/**
 * The events this consumer acts on. Objects are not strict: UniAuth adds fields (`standing` snapshots, `publishedAt`)
 * that this side does not read, and an additive field must not break the queue.
 */
const handledEvent = z.discriminatedUnion('type', [
  z.object({ ...envelope, type: z.literal('account.deleted'), userId: id }),
  z.object({ ...envelope, type: z.literal('account.merged'), requestId: id, fromUserId: id, toUserId: id }),
  z.object({ ...envelope, type: z.literal('account.locked'), userId: id }),
  z.object({ ...envelope, type: z.literal('school.changed'), version: z.number().int() }),
  z.object({ ...envelope, type: z.literal('consent.changed'), document: id, version: z.string().min(1).max(100) }),
]);
export type UniAuthEventMessage = z.infer<typeof handledEvent>;
export type UniAuthEvent = UniAuthEventMessage extends infer M
  ? M extends UniAuthEventMessage
    ? Omit<M, 'eventId' | 'at'>
    : never
  : never;

/**
 * Event types UniAuth publishes (docs/02-rpc-api.md §5) that UniCou deliberately does nothing for: sessions of a
 * sanctioned or re-synced account already end through the token-version check on refresh, and the school and staff
 * signals are read on demand (getSchoolStatus, getStaffScopes). Acked with an info line so a new type is not mistaken
 * for a dropped one; a type in neither list is an unknown one (warn + metric).
 */
const IGNORED_TYPES: ReadonlySet<string> = new Set([
  'account.unlocked',
  'sanction.created',
  'sanction.lifted',
  'standing.changed',
  'staff.changed',
  'school.verified',
  'school.verification_revoked',
  'school.declared',
  'school.student_id_decided',
  'school.pii_cleared',
]);
const HANDLED_TYPES: ReadonlySet<string> = new Set(handledEvent.options.map((o) => o.shape.type.value));

export async function handleUniAuthEvents(batch: MessageBatch, env: Env): Promise<void> {
  for (const msg of batch.messages) {
    const raw: unknown = msg.body;
    const type = typeof raw === 'object' && raw !== null && 'type' in raw && typeof raw.type === 'string' ? raw.type : 'invalid';
    const parsed = handledEvent.safeParse(raw);
    if (!parsed.success) {
      // A body that cannot be parsed will not parse on a retry either: acknowledge it loudly instead of looping.
      if (!HANDLED_TYPES.has(type)) {
        const known = IGNORED_TYPES.has(type);
        writeQueueMetric(env, 'uniauth-events', known ? 'ignored' : 'unknown_type', type);
        log(known ? 'info' : 'warn', { msg: known ? 'uniauth event ignored' : 'uniauth event of unknown type', type, message_id: msg.id });
      } else {
        writeQueueMetric(env, 'uniauth-events', 'invalid', type);
        log('error', {
          msg: 'uniauth event invalid',
          type,
          message_id: msg.id,
          issues: parsed.error.issues.slice(0, 3).map((i) => i.path.join('.')),
        });
        captureError(new Error(`uniauth event of type ${type} failed validation`), { route: 'queue:uniauth-events' });
      }
      msg.ack();
      continue;
    }
    const event = parsed.data;
    try {
      await processOnce(env, `uniauth-event:${event.eventId}`, () => apply(env, event));
      writeQueueMetric(env, 'uniauth-events', 'ok', event.type);
      msg.ack();
    } catch (e) {
      writeQueueMetric(env, 'uniauth-events', 'retry', event.type);
      log('error', {
        msg: 'uniauth event failed',
        type: event.type,
        event_id: event.eventId,
        err: e instanceof Error ? e.message : 'unknown',
      });
      // Backoff like the push queue, so a UniAuth outage is not hammered by every retry at once.
      msg.retry({ delaySeconds: backoffSeconds(typeof msg.attempts === 'number' ? msg.attempts : 1) });
    }
  }
}

/**
 * uniauth-events-unicou-dlq: events whose consumer threw on every try. The effect (a deletion, a lock, a merge) did not
 * happen here, so each one is logged with its ids and reported; an operator replays it or fixes the data by hand.
 */
export function handleUniAuthDeadLetters(batch: MessageBatch, env: Env): void {
  for (const msg of batch.messages) {
    const b: unknown = msg.body;
    const o = typeof b === 'object' && b !== null ? (b as Record<string, unknown>) : {};
    const type = typeof o.type === 'string' ? o.type : 'invalid';
    writeQueueMetric(env, 'uniauth-events-dlq', 'dead_letter', type);
    log('error', {
      msg: 'uniauth event dead letter',
      message_id: msg.id,
      type,
      event_id: typeof o.eventId === 'string' ? o.eventId : undefined,
      attempts: msg.attempts,
    });
  }
  captureError(new Error(`uniauth events: ${batch.messages.length} message(s) reached the dead-letter queue`), {
    route: 'queue:uniauth-events-dlq',
  });
  batch.ackAll();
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
      await runBatch(db, revokeAllForUser(db, event.userId));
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
    default: {
      // Adding a type to handledEvent without a case here no longer compiles.
      const unhandled: never = event;
      throw new Error(`unhandled uniauth event ${JSON.stringify(unhandled)}`);
    }
  }
}
