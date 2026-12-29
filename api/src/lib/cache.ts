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
import { getContext } from 'hono/context-storage';
import { cacheVersions, createDb, type Database } from '../db';
import { read, runRead, type Read } from '../db/read';
import type { AppEnv, Env } from '../env';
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

/** The versions of `namespaces`, to ride another statement; `cached()` then finds them read (as new as this request). */
export function versionsRead(db: Database, namespaces: readonly string[]): Read<void> {
  const rows = db
    .select({ ns: cacheVersions.ns, version: cacheVersions.version })
    .from(cacheVersions)
    .where(inArray(cacheVersions.ns, [...namespaces]));
  return read([rows], ([found]) => {
    const until = now() + VERSION_MEMO_MS;
    for (const ns of namespaces) memo.set(ns, { version: String(found.find((r) => r.ns === ns)?.version ?? 0), until });
  });
}

/** Reads several versions in one statement when this isolate does not know them all; a failure is left to `cached()`. */
export async function primeVersions(env: Env, namespaces: readonly string[]): Promise<void> {
  const t = now();
  if (namespaces.every((ns) => (memo.get(ns)?.until ?? 0) > t)) return;
  const db = createDb(env.UNICOU_DB);
  await runRead(db, versionsRead(db, namespaces)).catch(() => undefined);
}

/** Bump every namespace in `namespaces` (duplicates are fine). Empty = nothing to do. */
export async function bumpVersions(env: Env, namespaces: readonly string[]): Promise<void> {
  // Rows are locked as they are written: one order for every caller, so two overlapping bumps cannot deadlock.
  const list = [...new Set(namespaces)].sort();
  if (list.length === 0) return;
  const db = createDb(env.UNICOU_DB);
  for (let i = 0; i < list.length; i += BUMP_CHUNK) {
    const chunk = list.slice(i, i + BUMP_CHUNK);
    // `WHERE true` keeps SQLite from reading ON CONFLICT as part of the SELECT's join.
    await db.execute(
      sql`INSERT INTO cache_versions (ns, version) SELECT value, 1 FROM ${listTable(chunk)} WHERE true ORDER BY value ON CONFLICT (ns) DO UPDATE SET version = cache_versions.version + 1`,
    );
  }
  for (const ns of list) memo.delete(ns);
}

export const bumpVersion = (env: Env, ns: string): Promise<void> => bumpVersions(env, [ns]);

function entryRequest(ns: string, version: string, key: string): Request {
  return new Request(`${INTERNAL_CACHE_ORIGIN}/rt/${encodeURIComponent(ns)}/${version}/${encodeURIComponent(key)}`);
}

/**
 * The entry, or `compute()` and store it. A cache failure never fails the request.
 */
async function readThrough<T>(entry: Request, ns: string, ttlSeconds: number, compute: () => Promise<T>): Promise<T> {
  let cache: Cache;
  try {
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
    const put = cache
      .put(entry, new Response(body, { headers: { 'Content-Type': 'application/json', 'Cache-Control': `max-age=${ttlSeconds}` } }))
      .catch((e: unknown) => {
        console.warn(JSON.stringify({ level: 'warn', msg: 'cache write failed', ns, err: String(e) }));
      });
    try {
      getContext<AppEnv>().executionCtx.waitUntil(put);
    } catch {
      await put;
    }
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'cache write failed', ns, err: String(e) }));
  }
  return value;
}

export async function cached<T>(env: Env, ns: string, key: string, ttlSeconds: number, compute: () => Promise<T>): Promise<T> {
  let version: string;
  try {
    version = await getVersion(env, ns);
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'cache read failed', ns, err: String(e) }));
    return compute();
  }
  return readThrough(entryRequest(ns, version, key), ns, ttlSeconds, compute);
}

/**
 * Content that never changes under its key, because `key` names the revision of everything in it (SDD §22.77). There is
 * nothing to invalidate: the caller reads the current ids and revisions from the database first, with the authorisation,
 * so an edit asks for another key and a deleted row for none. The entry must be the same for everyone who may read it.
 */
export function cachedRevision<T>(ns: string, key: string, ttlSeconds: number, compute: () => Promise<T>): Promise<T> {
  return readThrough(entryRequest(ns, 'fixed', key), ns, ttlSeconds, compute);
}
