/**
 * KV versioned read-through cache (SDD §12.1, 承襲 UniBooks). Only for course detail (`course:<cid>`)
 * and my-courses (`user-courses:<uid>`); never for answers, correct answers (student view) or attendance.
 *  - Entry key   `c:<ns>:<version>:<key>`; version key `v:<ns>`.
 *  - Versions are memoised in-isolate for 30 s; a bump in this isolate updates the memo at once.
 *  - KV failure never fails the request: fall back to computing.
 *  - Authorisation must happen BEFORE calling cached().
 */
import type { Context, MiddlewareHandler } from 'hono';
import type { AppEnv, Env } from '../env';
import { uuidv7 } from './ids';
import { now, SECOND } from './time';

export const VERSION_MEMO_MS = 30 * SECOND;
/** KV's minimum expirationTtl. */
const KV_MIN_TTL_SECONDS = 60;

const memo = new Map<string, { version: string; until: number }>();

export function _resetCacheMemo(): void {
  memo.clear();
}

export async function getVersion(env: Env, ns: string): Promise<string> {
  const hit = memo.get(ns);
  const t = now();
  if (hit && hit.until > t) return hit.version;
  const version = (await env.KV.get(`v:${ns}`)) ?? '0';
  memo.set(ns, { version, until: t + VERSION_MEMO_MS });
  return version;
}

/** New version string; time-ordered so concurrent bumps never resurrect an older value. */
export async function bumpVersion(env: Env, ns: string): Promise<string> {
  const version = uuidv7();
  memo.set(ns, { version, until: now() + VERSION_MEMO_MS });
  await env.KV.put(`v:${ns}`, version);
  return version;
}

export async function cached<T>(env: Env, ns: string, key: string, ttlSeconds: number, compute: () => Promise<T>): Promise<T> {
  let entryKey: string;
  try {
    entryKey = `c:${ns}:${await getVersion(env, ns)}:${key}`;
    const hit = await env.KV.get<T>(entryKey, 'json');
    if (hit !== null) return hit;
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'kv cache read failed', ns, err: String(e) }));
    return compute();
  }
  const value = await compute();
  try {
    await env.KV.put(entryKey, JSON.stringify(value), { expirationTtl: Math.max(ttlSeconds, KV_MIN_TTL_SECONDS) });
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'kv cache write failed', ns, err: String(e) }));
  }
  return value;
}

export const CACHE_VERSION_HEADER = 'X-Cache-Version';

/**
 * Route middleware for writes: after a 2xx response, bump the given namespaces and expose the new
 * version as X-Cache-Version. A failed bump is logged, not surfaced (the data write already succeeded).
 */
export const invalidates =
  (namespaces: (c: Context<AppEnv>) => string | string[]): MiddlewareHandler<AppEnv> =>
  async (c, next) => {
    await next();
    if (c.res.status < 200 || c.res.status >= 300) return;
    const list = [namespaces(c)].flat();
    let last = '';
    for (const ns of list) {
      try {
        last = await bumpVersion(c.env, ns);
      } catch (e) {
        console.error(
          JSON.stringify({ level: 'error', msg: 'kv version bump failed', ns, request_id: c.get('requestId'), err: String(e) }),
        );
      }
    }
    if (last !== '') c.res.headers.set(CACHE_VERSION_HEADER, last);
  };
