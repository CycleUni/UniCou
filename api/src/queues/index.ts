/**
 * Queue consumer dispatch. Handlers are registered per queue family as features land
 * (M1-B09 email, M4-B02 export, M5-B10 push); consumer bindings are added to wrangler.jsonc then.
 * Each handler acks/retries per message; an unknown queue retries so nothing is silently dropped.
 */
import type { Env } from '../env';
import { handleEmailBatch } from './email';
import { handleExportBatch } from './export';
import { handlePushBatch } from './push';

export type QueueHandler = (batch: MessageBatch, env: Env, ctx: ExecutionContext) => Promise<void>;

export const QUEUE_HANDLERS: Record<'email' | 'push' | 'export', QueueHandler | undefined> = {
  email: (batch, env) => handleEmailBatch(batch, env),
  push: (batch, env) => handlePushBatch(batch, env),
  export: (batch, env) => handleExportBatch(batch, env),
};

/** `unicou-email`, `unicou-email-staging` → `email`; DLQs (`*-dlq`) are not consumed here. */
export function queueFamily(queueName: string): keyof typeof QUEUE_HANDLERS | null {
  const m = /^unicou-(email|push|export)(?:-(?:staging|dev))?$/.exec(queueName);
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
