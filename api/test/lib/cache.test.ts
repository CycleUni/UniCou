import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { Hono } from 'hono';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import type { AppEnv, Env } from '../../src/env';
import { _resetCacheMemo, bumpVersion, cached, getVersion, invalidates, VERSION_MEMO_MS } from '../../src/lib/cache';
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

describe('KV versioned read-through cache (SDD §12.1)', () => {
  it('computes once, then serves from KV until the namespace is bumped', async () => {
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
    await env.UNICOU_KV.put(`v:${n}`, 'other-isolate'); // simulate a bump elsewhere
    expect(await getVersion(env, n)).toBe('0');
    t += VERSION_MEMO_MS + 1;
    expect(await getVersion(env, n)).toBe('other-isolate');
  });

  it('falls back to computing when KV throws', async () => {
    const broken = {
      get: () => Promise.reject(new Error('kv down')),
      put: () => Promise.reject(new Error('kv down')),
    } as unknown as KVNamespace;
    const env = testEnv({ UNICOU_KV: broken });
    expect(await cached(env, ns(), 'k', 60, () => Promise.resolve('fresh'))).toBe('fresh');
  });

  it('invalidates() bumps on 2xx and exposes X-Cache-Version; skips on errors', async () => {
    const env = testEnv();
    const n = ns();
    const h = new Hono<AppEnv>()
      .post(
        '/ok',
        invalidates(() => n),
        (c) => c.json({ ok: true }),
      )
      .post(
        '/fail',
        invalidates(() => n),
        (c) => c.json({ ok: false }, 409),
      );
    const before = await getVersion(env, n);
    const fail = await h.request('/fail', { method: 'POST' }, env);
    expect(fail.headers.get('X-Cache-Version')).toBeNull();
    expect(await getVersion(env, n)).toBe(before);

    const ok = await h.request('/ok', { method: 'POST' }, env);
    const v = ok.headers.get('X-Cache-Version');
    expect(v).not.toBeNull();
    _resetCacheMemo();
    expect(await getVersion(env, n)).toBe(v);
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
