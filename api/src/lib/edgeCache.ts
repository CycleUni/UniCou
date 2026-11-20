/**
 * Edge cache (Cache API) for viewer-independent responses only (SDD §12.2): /config, /error-codes,
 * and — after authorisation — immutable file objects. Per-viewer statistics use viewerEdgeCache (M4-B08).
 * Keys are synthetic internal URLs; cache failures fall back to computing.
 */
import type { Context } from 'hono';
import type { AppEnv } from '../env';

export const INTERNAL_CACHE_ORIGIN = 'https://cache.unicou.internal';
export const PUBLIC_CACHE_CONTROL = 'public, max-age=300, stale-while-revalidate=3600';
export const IMMUTABLE_CACHE_CONTROL = 'public, max-age=31536000, immutable';

export function internalCacheKey(path: string): Request {
  return new Request(`${INTERNAL_CACHE_ORIGIN}/v1/${path.replace(/^\/+/, '')}`);
}

/**
 * Serve `compute()` through caches.default under `path`. Only 200 responses are stored.
 * The stored copy carries `cacheControl`; so does the response handed back to the client.
 */
export async function edgeCached(
  c: Context<AppEnv>,
  path: string,
  compute: () => Promise<Response> | Response,
  cacheControl = PUBLIC_CACHE_CONTROL,
): Promise<Response> {
  const key = internalCacheKey(path);
  let cache: Cache | undefined;
  try {
    cache = caches.default;
    const hit = await cache.match(key);
    if (hit) {
      const res = new Response(hit.body, hit);
      res.headers.set('X-Edge-Cache', 'hit');
      return res;
    }
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'edge cache read failed', path, err: String(e) }));
    cache = undefined;
  }
  const fresh = await compute();
  if (fresh.status !== 200) return fresh;
  const res = new Response(fresh.body, fresh);
  res.headers.set('Cache-Control', cacheControl);
  if (cache) {
    const store = cache.put(key, res.clone()).catch((e: unknown) => {
      console.warn(JSON.stringify({ level: 'warn', msg: 'edge cache write failed', path, err: String(e) }));
    });
    try {
      c.executionCtx.waitUntil(store);
    } catch {
      await store; // no execution context (unit tests)
    }
  }
  res.headers.set('X-Edge-Cache', 'miss');
  return res;
}
