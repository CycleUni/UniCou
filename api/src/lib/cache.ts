/**
 * Versioned read-through cache (SDD §12.1). Only for course detail (`course:<cid>`), my-courses
 * (`user-courses:<uid>`) and the school period tables and the site notice (`site-notice`); never for answers, correct answers (student view) or attendance.
 *  - Versions live in the cache_versions table (no row = 0); a bump is ONE upsert for any number of namespaces,
 *    so invalidating every member of a course costs one statement, not a KV write per member (KV allows 1000 a day).
 *  - Entries live in the Cache API (caches.default, per data center, no write quota) under
 *    `<internal origin>/rt/<ns>/<version>/<key>`; a bump makes every data center miss, since the key changes.
 *  - Versions are memoised in-isolate for 30 s; a bump in this isolate drops the memo at once.
 *  - A cache or version failure never fails the request: fall back to computing.
 *  - Authorisation must happen BEFORE calling cached().
 *  - Entries are shared across viewers of a namespace: never cache staff-only fields (e.g. a course's
 *    join_code); strip them before cached() and read them live for the viewers allowed to see them.
 */
import { inArray, sql } from 'drizzle-orm';
import { cacheVersions, createDb } from '../db';
import type { Env } from '../env';
import { INTERNAL_CACHE_ORIGIN } from './edgeCache';
import { listTable } from './sql';
import { now, SECOND } from './time';

export const VERSION_MEMO_MS = 30 * SECOND;
/** Namespaces per upsert: keeps one statement well under D1's statement size limit. */
const BUMP_CHUNK = 500;

const memo = new Map<string, { version: string; until: number }>();

export function _resetCacheMemo(): void {
  memo.clear();
}

export async function getVersion(env: Env, ns: string): Promise<string> {
  const hit = memo.get(ns);
  const t = now();
  if (hit && hit.until > t) return hit.version;
  const [row] = await createDb(env.UNICOU_DB)
    .select({ version: cacheVersions.version })
    .from(cacheVersions)
    .where(inArray(cacheVersions.ns, [ns]))
    .limit(1);
  const version = String(row?.version ?? 0);
  memo.set(ns, { version, until: t + VERSION_MEMO_MS });
  return version;
}

/** Bump every namespace in `namespaces` (duplicates are fine). Empty = nothing to do. */
export async function bumpVersions(env: Env, namespaces: readonly string[]): Promise<void> {
  const list = [...new Set(namespaces)];
  if (list.length === 0) return;
  const db = createDb(env.UNICOU_DB);
  for (let i = 0; i < list.length; i += BUMP_CHUNK) {
    const chunk = list.slice(i, i + BUMP_CHUNK);
    // `WHERE true` keeps SQLite from reading ON CONFLICT as part of the SELECT's join.
    await db.execute(
      sql`INSERT INTO cache_versions (ns, version) SELECT value, 1 FROM ${listTable(chunk)} WHERE true ON CONFLICT (ns) DO UPDATE SET version = cache_versions.version + 1`,
    );
  }
  for (const ns of list) memo.delete(ns);
}

export const bumpVersion = (env: Env, ns: string): Promise<void> => bumpVersions(env, [ns]);

function entryRequest(ns: string, version: string, key: string): Request {
  return new Request(`${INTERNAL_CACHE_ORIGIN}/rt/${encodeURIComponent(ns)}/${version}/${encodeURIComponent(key)}`);
}

export async function cached<T>(env: Env, ns: string, key: string, ttlSeconds: number, compute: () => Promise<T>): Promise<T> {
  let entry: Request;
  let cache: Cache;
  try {
    entry = entryRequest(ns, await getVersion(env, ns), key);
    cache = caches.default;
    const hit = await cache.match(entry);
    if (hit) return await hit.json();
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'cache read failed', ns, err: String(e) }));
    return compute();
  }
  const value = await compute();
  if (value === null || value === undefined) return value; // a miss stays a miss
  try {
    const body = JSON.stringify(value);
    await cache.put(
      entry,
      new Response(body, { headers: { 'Content-Type': 'application/json', 'Cache-Control': `max-age=${ttlSeconds}` } }),
    );
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'cache write failed', ns, err: String(e) }));
  }
  return value;
}
