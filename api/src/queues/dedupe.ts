/**
 * Queue de-duplication (SDD §14.3, §7 #25). Queues deliver at least once, so consumers check
 * queue_dedupe before work and record the key only AFTER the work succeeded (承襲 UniBooks
 * `email_sent` ordering): a crash between work and record re-runs the work, never drops it.
 */
import type { Env } from '../env';
import { now } from '../lib/time';

export type DedupeOutcome = 'processed' | 'duplicate';

export async function alreadyProcessed(env: Env, key: string): Promise<boolean> {
  const row = await env.DB.prepare(`SELECT 1 AS hit FROM queue_dedupe WHERE key = ?`).bind(key).first<{ hit: number }>();
  return row !== null;
}

export async function markProcessed(env: Env, key: string): Promise<void> {
  await env.DB.prepare(`INSERT OR IGNORE INTO queue_dedupe (key, created_at) VALUES (?, ?)`).bind(key, now()).run();
}

/** Run `work` unless `key` was already processed. Errors propagate (the caller retries the message). */
export async function processOnce(env: Env, key: string, work: () => Promise<void>): Promise<DedupeOutcome> {
  if (await alreadyProcessed(env, key)) return 'duplicate';
  await work();
  await markProcessed(env, key);
  return 'processed';
}
