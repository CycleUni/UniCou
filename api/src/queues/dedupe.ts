/**
 * Queue de-duplication (SDD §14.3, §7 #25). Queues deliver at least once, so consumers check
 * queue_dedupe before work and record the key only AFTER the work succeeded (following UniBooks
 * `email_sent` ordering): a crash between work and record re-runs the work, never drops it.
 */
import { eq, sql } from 'drizzle-orm';
import { createDb, queueDedupe } from '../db';
import type { Env } from '../env';
import { now } from '../lib/time';

export type DedupeOutcome = 'processed' | 'duplicate';

export async function alreadyProcessed(env: Env, key: string): Promise<boolean> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ hit: sql`1` })
    .from(queueDedupe)
    .where(eq(queueDedupe.key, key))
    .limit(1);
  return row !== undefined;
}

export async function markProcessed(env: Env, key: string): Promise<void> {
  await createDb(env.UNICOU_DB).insert(queueDedupe).values({ key, createdAt: now() }).onConflictDoNothing();
}

/** Run `work` unless `key` was already processed. Errors propagate (the caller retries the message). */
export async function processOnce(env: Env, key: string, work: () => Promise<void>): Promise<DedupeOutcome> {
  if (await alreadyProcessed(env, key)) return 'duplicate';
  await work();
  await markProcessed(env, key);
  return 'processed';
}
