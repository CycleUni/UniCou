/** The shared staging environment (docs/staging.md): derived from production's configuration, sharing none of its resources. */
import { describe, expect, it } from 'vitest';
import stagingRaw from '../../staging.json?raw';
import wranglerRaw from '../../wrangler.jsonc?raw';
import { stripJsonc } from '../../scripts/deploy-config.mjs';
import { assertStagingDatabase, missingStagingIds, stagingConfig, type StagingSettings } from '../../scripts/staging-config.mjs';
import { queueFamily } from '../../src/queues';

const production = JSON.parse(stripJsonc(wranglerRaw)) as Record<string, unknown>;
const committed = JSON.parse(stagingRaw) as StagingSettings;
const ids = { account_id: 'acc', hyperdrive_id: 'hd-staging', kv_id: 'kv-staging', database_host: 'ep-staging.example.neon.tech' };
const staging: StagingSettings = { ...committed, ...ids };
const cfg = stagingConfig(production, staging);

/** Every value under a key that names a resource of the account. */
function resources(node: unknown, found: string[] = []): string[] {
  const names = ['id', 'bucket_name', 'queue', 'dead_letter_queue', 'service', 'namespace_id', 'dataset', 'pattern'];
  if (Array.isArray(node)) for (const x of node) resources(x, found);
  else if (typeof node === 'object' && node !== null)
    for (const [k, v] of Object.entries(node)) {
      if (names.includes(k) && typeof v === 'string') found.push(v);
      else resources(v, found);
    }
  return found;
}

describe('staging configuration', () => {
  it('names no resource of production', () => {
    const live = resources(production);
    expect(live.length).toBeGreaterThan(30);
    expect(resources(cfg).filter((r) => live.includes(r))).toEqual([]);
    expect(cfg.name).toBe('unicou-staging');
    expect(cfg.services).toEqual([{ binding: 'UNICOU_AUTH', service: 'uniauth-staging', entrypoint: 'UniCouClient' }]);
  });

  it('has no cron, no preview and one address', () => {
    expect(cfg).not.toHaveProperty('triggers');
    expect(cfg).not.toHaveProperty('previews');
    expect(cfg.routes).toEqual([{ pattern: 'staging.unicou.app', custom_domain: true }]);
    expect([cfg.workers_dev, cfg.preview_urls]).toEqual([false, false]);
  });

  it('every queue it consumes has a handler', () => {
    const { consumers } = cfg.queues as { consumers: { queue: string }[] };
    expect(consumers.map((c) => [c.queue, queueFamily(c.queue)])).toEqual([
      ['unicou-export-staging', 'export'],
      ['unicou-push-staging', 'push'],
      ['unicou-push-staging-dlq', 'push-dlq'],
      ['uniauth-events-unicou-staging', 'events'],
      ['uniauth-events-unicou-staging-dlq', 'events-dlq'],
    ]);
  });

  it('stops at a kind of resource it does not know, and at a var production does not have', () => {
    expect(() => stagingConfig({ ...production, d1_databases: [] }, staging)).toThrow(/d1_databases/);
    expect(() => stagingConfig(production, { ...staging, vars: { TYPO: '1' } })).toThrow(/TYPO/);
  });

  it('lists the ids still to be filled in', () => {
    expect(missingStagingIds({ ...staging, kv_id: '' })).toEqual(['kv_id']);
    expect(missingStagingIds(staging)).toEqual([]);
  });
});

describe('staging database guard', () => {
  it('accepts the staging host only', () => {
    const at = (host: string) => () => {
      assertStagingDatabase(`postgres://u:p@${host}/unicou`, staging);
    };
    expect(at('ep-staging.example.neon.tech')).not.toThrow();
    expect(at('ep-production.example.neon.tech')).toThrow(/nothing was done/);
    expect(at('ep-staging-pooler.example.neon.tech')).toThrow(/nothing was done/);
    expect(() => {
      assertStagingDatabase(undefined, staging);
    }).toThrow(/DATABASE_URL/);
    expect(() => {
      assertStagingDatabase('postgres://u:p@/unicou', { ...staging, database_host: '' });
    }).toThrow(/database_host/);
  });
});
