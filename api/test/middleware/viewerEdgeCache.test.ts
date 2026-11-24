/** SDD §12.2 / §17.1 統計快取: authorise first, per-student keys, stats_rev versioning, private to browsers. */
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { env } from 'cloudflare:workers';
import { Hono } from 'hono';
import { describe, expect, it } from 'vitest';
import type { AppEnv } from '../../src/env';
import { requireAuth } from '../../src/middleware/auth';
import { viewerCacheKey, viewerEdgeCache } from '../../src/middleware/cache';
import { MEMBER, requireCourseRole } from '../../src/middleware/courseRole';
import { errorHandler } from '../../src/middleware/error';
import { requestId } from '../../src/middleware/requestId';
import { testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

let computed = 0;
const h = new Hono<AppEnv>();
h.use('*', requestId());
h.get('/c/:cid/me', requireAuth(), requireCourseRole(MEMBER), viewerEdgeCache(`test-${crypto.randomUUID()}`), (c) => {
  computed++;
  return c.json({ viewer: c.get('userId'), n: computed });
});
h.onError(errorHandler);

async function get(path: string, headers: Record<string, string>) {
  const ctx = createExecutionContext();
  const res = await h.request(path, { headers }, testEnv(), ctx);
  await waitOnExecutionContext(ctx);
  return res;
}

describe('viewerEdgeCache', () => {
  it('students never share entries; staff share one per version; browsers get private, no-store', async () => {
    const t = await createUser({ role: 'teacher' });
    const ta = await createUser({ role: 'ta' });
    const cid = await createCourse(t);
    await addMember(cid, ta, 'ta');
    const a = await createUser();
    const b = await createUser();
    await addMember(cid, a, 'student', 1);
    await addMember(cid, b, 'student', 2);

    const ra = await get(`/c/${cid}/me`, await bearer(a));
    expect(ra.headers.get('Cache-Control')).toBe('private, no-store');
    expect(ra.headers.get('Vary')).toBe('Cookie, Authorization');
    expect(ra.headers.get('X-Edge-Cache')).toBe('miss');
    const ra2 = await get(`/c/${cid}/me`, await bearer(a));
    expect(ra2.headers.get('X-Edge-Cache')).toBe('hit');
    const rb = await get(`/c/${cid}/me`, await bearer(b));
    expect((await rb.json<{ viewer: string }>()).viewer).toBe(b.id); // B never gets A's cached body

    const s1 = await (await get(`/c/${cid}/me`, await bearer(t))).json<{ viewer: string }>();
    const s2 = await get(`/c/${cid}/me`, await bearer(ta));
    expect(s2.headers.get('X-Edge-Cache')).toBe('hit'); // owner and ta share the staff entry
    expect(await s2.json()).toEqual(s1);
  });

  it('a stats_rev bump makes the old entry unreachable', async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    const first = await (await get(`/c/${cid}/me`, await bearer(t))).json<{ n: number }>();
    await env.DB.prepare(`UPDATE courses SET stats_rev = stats_rev + 1 WHERE id = ?`).bind(cid).run();
    const second = await (await get(`/c/${cid}/me`, await bearer(t))).json<{ n: number }>();
    expect(second.n).toBeGreaterThan(first.n);
  });

  it('unauthorised requests never reach the cache', async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    const outsider = await createUser();
    const before = computed;
    expect((await get(`/c/${cid}/me`, await bearer(outsider))).status).toBe(404);
    expect((await get(`/c/${cid}/me`, {})).status).toBe(401);
    expect(computed).toBe(before);
  });

  it('keys embed route, course, version, role and (students only) the user id; query is order-normalised', () => {
    const k1 = viewerCacheKey('r', 'c', 3, { staff: false, userId: 'u' }, new URLSearchParams('b=2&a=1'));
    const k2 = viewerCacheKey('r', 'c', 3, { staff: false, userId: 'u' }, new URLSearchParams('a=1&b=2'));
    expect(k1.url).toBe('https://cache.unicou.internal/v1/r/c/c/r/3/role/student/u/u?a=1&b=2');
    expect(k2.url).toBe(k1.url);
    expect(viewerCacheKey('r', 'c', 3, { staff: true, userId: 'u' }, new URLSearchParams()).url).toBe(
      'https://cache.unicou.internal/v1/r/c/c/r/3/role/staff',
    );
  });
});
