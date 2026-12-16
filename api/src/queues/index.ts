/**
 * Queue consumer dispatch. Handlers are registered per queue family as features land
 * (M4-B02 export, M5-B10 push; e-mail was removed); consumer bindings are added to wrangler.jsonc then.
 * Each handler acks/retries per message; an unknown queue retries so nothing is silently dropped.
 */
import type { Env } from '../env';
import { handleExportBatch } from './export';
import { handlePushBatch, handlePushDeadLetters } from './push';
import { handleUniAuthEvents } from './uniauthEvents';

export type QueueHandler = (batch: MessageBatch, env: Env, ctx: ExecutionContext) => Promise<void>;

export const QUEUE_HANDLERS: Record<'push' | 'push-dlq' | 'export' | 'events', QueueHandler | undefined> = {
  push: (batch, env) => handlePushBatch(batch, env),
  'push-dlq': (batch) => {
    handlePushDeadLetters(batch);
    return Promise.resolve();
  },
  export: (batch, env) => handleExportBatch(batch, env),
  events: (batch, env) => handleUniAuthEvents(batch, env),
};

/** `unicou-push`, `unicou-push-staging` → `push`; `unicou-push-dlq` → `push-dlq`; other DLQs (`*-dlq`) are not consumed here. */
export function queueFamily(queueName: string): keyof typeof QUEUE_HANDLERS | null {
  if (/^unicou-push(?:-(?:staging|dev))?-dlq$/.test(queueName)) return 'push-dlq';
  const m = /^(?:unicou-(push|export)|uniauth-events-unicou)(?:-(?:staging|dev))?$/.exec(queueName);
  if (queueName.startsWith('uniauth-events-unicou')) return /-dlq$/.test(queueName) ? null : 'events';
  return m ? (m[1] as keyof typeof QUEUE_HANDLERS) : null;
}

export async function dispatchQueue(batch: MessageBatch, env: Env, ctx: ExecutionContext): Promise<void> {
  const family = queueFamily(batch.queue);
  const handler = family ? QUEUE_HANDLERS[family] : undefined;
  if (!handler) {
    console.error(JSON.stringify({ level: 'error', msg: 'no handler for queue', queue: batch.queue, size: batch.messages.length }));
    batch.retryAll();
    return;
  }
  await handler(batch, env, ctx);
}
