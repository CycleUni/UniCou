/**
 * viewerEdgeCache — per-viewer statistics cache on the Cache API (SDD §12.2, D-16).
 *  1. Authorise first: mount AFTER requireAuth + requireCourseRole (which already read courses.stats_rev).
 *  2. Key: https://cache.unicou.internal/v1/<route-id>/c/<cid>/r/<stats_rev>/role/<staff|student>[/u/<uid>]?<sorted query>
 *     Student views ALWAYS include the user id; staff views share one entry per course and version.
 *  3. Freshness comes from stats_rev in the key (Cache API is per-colo with no global purge), so the
 *     stored copy only carries `max-age=STATS_CACHE_TTL` for eviction.
 *  4. The browser always gets `private, no-store` + `Vary: Cookie, Authorization`.
 *  5. Any Cache API failure falls back to computing.
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { INTERNAL_CACHE_ORIGIN } from '../lib/edgeCache';
import { POLICY } from '../lib/policy';
import { getAuth } from './auth';
import { getCourse, isStaff } from './courseRole';

export function viewerCacheKey(
  routeId: string,
  courseId: string,
  statsRev: number,
  view: { staff: boolean; userId: string },
  search: URLSearchParams,
): Request {
  const sorted = [...search.entries()].sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
  const qs = new URLSearchParams(sorted).toString();
  const who = view.staff ? 'role/staff' : `role/student/u/${view.userId}`;
  return new Request(`${INTERNAL_CACHE_ORIGIN}/v1/${routeId}/c/${courseId}/r/${statsRev}/${who}${qs ? `?${qs}` : ''}`);
}

const BROWSER_HEADERS = { 'Cache-Control': 'private, no-store', Vary: 'Cookie, Authorization' } as const;

export const viewerEdgeCache =
  (routeId: string): MiddlewareHandler<AppEnv> =>
  async (c, next) => {
    const course = getCourse(c);
    const key = viewerCacheKey(
      routeId,
      course.courseId,
      course.statsRev,
      { staff: isStaff(course.role), userId: getAuth(c).userId },
      new URL(c.req.url).searchParams,
    );
    let cache: Cache | null = null;
    try {
      cache = caches.default;
      const hit = await cache.match(key);
      if (hit) {
        const res = new Response(hit.body, { status: hit.status, headers: hit.headers });
        for (const [k, v] of Object.entries(BROWSER_HEADERS)) res.headers.set(k, v);
        res.headers.set('X-Edge-Cache', 'hit');
        return res;
      }
    } catch (e) {
      console.warn(JSON.stringify({ level: 'warn', msg: 'viewer cache read failed', route: routeId, err: String(e) }));
      cache = null;
    }
    await next();
    if (c.res.status === 200 && cache !== null) {
      const stored = c.res.clone();
      const toStore = new Response(stored.body, {
        status: 200,
        headers: {
          'Content-Type': stored.headers.get('Content-Type') ?? 'application/json',
          'Cache-Control': `public, max-age=${POLICY.STATS_CACHE_TTL_SECONDS}`,
        },
      });
      const put = cache.put(key, toStore).catch((e: unknown) => {
        console.warn(JSON.stringify({ level: 'warn', msg: 'viewer cache write failed', route: routeId, err: String(e) }));
      });
      try {
        c.executionCtx.waitUntil(put);
      } catch {
        await put;
      }
    }
    for (const [k, v] of Object.entries(BROWSER_HEADERS)) c.res.headers.set(k, v);
    c.res.headers.set('X-Edge-Cache', 'miss');
    return undefined;
  };
