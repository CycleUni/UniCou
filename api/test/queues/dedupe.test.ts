import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch, getQueueResult } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import worker from '../../src/index';
import { cleanup } from '../../src/jobs/cleanup';
import { POLICY } from '../../src/lib/policy';
import { alreadyProcessed, processOnce } from '../../src/queues/dedupe';
import { queueFamily } from '../../src/queues';

const key = () => `mail:activate:${crypto.randomUUID()}`;

describe('processOnce (SDD §14.3)', () => {
  it('runs work once per key', async () => {
    const k = key();
    let runs = 0;
    const work = () => {
      runs++;
      return Promise.resolve();
    };
    expect(await processOnce(env, k, work)).toBe('processed');
    expect(await processOnce(env, k, work)).toBe('duplicate');
    expect(runs).toBe(1);
  });

  it('records the key only after the work succeeded, so a failure is retried', async () => {
    const k = key();
    await expect(processOnce(env, k, () => Promise.reject(new Error('provider 503')))).rejects.toThrow('provider 503');
    expect(await alreadyProcessed(env, k)).toBe(false);
    let runs = 0;
    expect(
      await processOnce(env, k, () => {
        runs++;
        return Promise.resolve();
      }),
    ).toBe('processed');
    expect(runs).toBe(1);
  });
});

describe('cleanup job', () => {
  it('deletes dedupe rows older than QUEUE_DEDUPE_TTL in batches of CRON_BATCH_LIMIT', async () => {
    const old = Date.now() - POLICY.QUEUE_DEDUPE_TTL - 1000;
    const total = POLICY.CRON_BATCH_LIMIT + 5;
    const stmts = Array.from({ length: total }, (_, i) =>
      env.UNICOU_DB.prepare(`INSERT INTO queue_dedupe (key, created_at) VALUES (?, ?)`).bind(`old:${i}`, old),
    );
    await env.UNICOU_DB.batch(stmts);
    await env.UNICOU_DB.prepare(`INSERT INTO queue_dedupe (key, created_at) VALUES ('fresh', ?)`).bind(Date.now()).run();

    expect(await cleanup(env)).toMatchObject({ queueDedupe: POLICY.CRON_BATCH_LIMIT, backlog: true });
    expect(await cleanup(env)).toMatchObject({ queueDedupe: 5, backlog: false });
    expect(await alreadyProcessed(env, 'fresh')).toBe(true);
  });
});

describe('queue dispatch', () => {
  it('maps queue names to families', () => {
    expect(queueFamily('unicou-export')).toBe('export');
    expect(queueFamily('unicou-email')).toBeNull(); // e-mail was removed
    expect(queueFamily('unicou-push-staging')).toBe('push');
    expect(queueFamily('unicou-export-dlq')).toBeNull();
    expect(queueFamily('unicou-push-dlq')).toBe('push-dlq');
    expect(queueFamily('other')).toBeNull();
  });

  it('retries every message when no handler is registered (never drops)', async () => {
    const batch = createMessageBatch('unicou-unknown', [{ id: 'm1', timestamp: new Date(), attempts: 1, body: {} }]);
    const ctx = createExecutionContext();
    await worker.queue(batch, env, ctx);
    const result = await getQueueResult(batch, ctx);
    expect(result.retryBatch.retry || result.retryMessages.length === 1).toBe(true);
  });
});
