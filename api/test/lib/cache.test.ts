import { DOWN } from '../pg';
import { d1 } from '../pg';
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { Hono } from 'hono';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { withDb } from '../../src/db';
import type { AppEnv, Env } from '../../src/env';
import { _resetCacheMemo, bumpVersion, bumpVersions, cached, getVersion, VERSION_MEMO_MS } from '../../src/lib/cache';
import { edgeCached, internalCacheKey } from '../../src/lib/edgeCache';
import { setClock } from '../../src/lib/time';
import { testEnv } from '../helpers/app';

let restoreClock: () => void = () => undefined;
let t = 1_790_000_000_000;
beforeEach(() => {
  _resetCacheMemo();
  restoreClock = setClock(() => t);
});
afterEach(() => {
  restoreClock();
});

const ns = () => `course:${crypto.randomUUID()}`;

describe('versioned read-through cache (SDD §12.1)', () => {
  it('computes once, then serves from the Cache API until the namespace is bumped', async () => {
    const env = testEnv();
    const n = ns();
    let calls = 0;
    const compute = () => Promise.resolve({ n: ++calls });
    expect(await cached(env, n, 'detail', 300, compute)).toEqual({ n: 1 });
    expect(await cached(env, n, 'detail', 300, compute)).toEqual({ n: 1 });
    await bumpVersion(env, n);
    expect(await cached(env, n, 'detail', 300, compute)).toEqual({ n: 2 });
  });

  it('memoises the version for 30 s, so another isolate’s bump is seen after the memo expires', async () => {
    const env = testEnv();
    const n = ns();
    expect(await getVersion(env, n)).toBe('0');
    // Another isolate bumps: the row changes, this isolate's memo does not.
    await d1.prepare('INSERT INTO cache_versions (ns, version) VALUES (?, 7)').bind(n).run();
    expect(await getVersion(env, n)).toBe('0');
    t += VERSION_MEMO_MS + 1;
    expect(await getVersion(env, n)).toBe('7');
  });

  it('bumps any number of namespaces in one go, each by one', async () => {
    const env = testEnv();
    const many = Array.from({ length: 1200 }, () => ns());
    await bumpVersions(env, [...many, many[0] as string]);
    await bumpVersions(env, many.slice(0, 2));
    _resetCacheMemo();
    expect(await getVersion(env, many[0] as string)).toBe('2');
    expect(await getVersion(env, many[1] as string)).toBe('2');
    expect(await getVersion(env, many[1199] as string)).toBe('1');
    await bumpVersions(env, []);
  });

  it('a bump in this isolate is seen at once', async () => {
    const env = testEnv();
    const n = ns();
    expect(await getVersion(env, n)).toBe('0');
    await bumpVersion(env, n);
    expect(await getVersion(env, n)).toBe('1');
  });

  it('does not cache a miss', async () => {
    const env = testEnv();
    const n = ns();
    let calls = 0;
    const compute = () => Promise.resolve(++calls > 1 ? 'found' : null);
    expect(await cached(env, n, 'k', 300, compute)).toBeNull();
    expect(await cached(env, n, 'k', 300, compute)).toBe('found');
  });

  it('falls back to computing when the version cannot be read', async () => {
    const broken = { connectionString: DOWN } as unknown as Hyperdrive;
    const env = testEnv({ UNICOU_DB: broken });
    expect(await cached(env, ns(), 'k', 60, () => Promise.resolve('fresh'))).toBe('fresh');
  });
});

describe('edgeCached (viewer-independent responses, SDD §12.2)', () => {
  const run = async (env: Env, path: string, compute: () => Response) => {
    const h = new Hono<AppEnv>().get('/x', (c) => edgeCached(c, path, compute));
    const ctx = createExecutionContext();
    const res = await h.request('/x', {}, env, ctx);
    await waitOnExecutionContext(ctx);
    return res;
  };

  it('stores 200 responses with public cache headers and serves hits', async () => {
    const env = testEnv();
    const path = `test/${crypto.randomUUID()}`;
    let calls = 0;
    const compute = () => Response.json({ n: ++calls });
    const first = await run(env, path, compute);
    expect(first.headers.get('X-Edge-Cache')).toBe('miss');
    expect(first.headers.get('Cache-Control')).toBe('public, max-age=300, stale-while-revalidate=3600');
    expect(await first.json()).toEqual({ n: 1 });
    const second = await run(env, path, compute);
    expect(second.headers.get('X-Edge-Cache')).toBe('hit');
    expect(await second.json()).toEqual({ n: 1 });
    await caches.default.delete(internalCacheKey(path));
  });

  it('does not store non-200 responses', async () => {
    const env = testEnv();
    const path = `test/${crypto.randomUUID()}`;
    await run(env, path, () => Response.json({}, { status: 503 }));
    expect(await caches.default.match(internalCacheKey(path))).toBeUndefined();
  });
});

describe('bumpVersions under concurrency', () => {
  it('takes overlapping namespaces in one order, so opposite callers do not deadlock', async () => {
    const env = testEnv();
    const many = Array.from({ length: 500 }, () => ns());
    await bumpVersions(env, many);
    const reversed = [...many].reverse();
    for (let round = 0; round < 10; round++) {
      // Each on a client of its own, as two requests have.
      await Promise.all([many, reversed].map((list) => withDb(undefined, () => bumpVersions(env, list))));
    }
    _resetCacheMemo();
    expect(await getVersion(env, many[0] as string)).toBe('21');
  });
});
