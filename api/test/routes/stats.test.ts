/** /courses/{cid}/stats/* routes: staff-only, cached privately, 202 for very large courses. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { computeStatsRoute } from '../../src/services/stats/stats';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { liveCourse } from '../helpers/live';

describe('stats routes', () => {
  it('serve students / folders / summary to staff with private caching; students are 403', async () => {
    const lc = await liveCourse(2);
    for (const path of ['students', 'folders', 'summary']) {
      const res = await call('GET', `/courses/${lc.cid}/stats/${path}`, { headers: lc.staffHeaders });
      expect(res.status, path).toBe(200);
      expect(res.headers.get('Cache-Control')).toBe('private, no-store');
      expect((await call('GET', `/courses/${lc.cid}/stats/${path}`, { headers: await bearer(lc.students[0] ?? lc.teacher) })).status).toBe(
        403,
      );
    }
    const page = await (
      await call('GET', `/courses/${lc.cid}/stats/students?limit=1`, { headers: lc.staffHeaders })
    ).json<{ results: unknown[]; next_cursor: string }>();
    expect(page.results).toHaveLength(1);
    expect(page.next_cursor).not.toBeNull();
  });

  it('answers 202 and queues a background computation above STATS_SYNC_MAX_ROWS', async () => {
    const lc = await liveCourse(0);
    const sent: unknown[] = [];
    const q = { send: (b: unknown) => (sent.push(b), Promise.resolve()) } as unknown as Queue;
    const { testEnv } = await import('../helpers/app');
    // Pretend the course is huge without inserting 50k rows.
    const stub = {
      prepare: (sql: string) =>
        /count\(\*\).* from "responses" .*join "activities"/i.test(sql)
          ? {
              bind: () => ({
                first: () => Promise.resolve({ n: POLICY.STATS_SYNC_MAX_ROWS + 1 }),
                raw: () => Promise.resolve([[POLICY.STATS_SYNC_MAX_ROWS + 1]]),
              }),
            }
          : env.UNICOU_DB.prepare(sql),
      batch: env.UNICOU_DB.batch.bind(env.UNICOU_DB),
    } as unknown as D1Database;
    const res = await call('GET', `/courses/${lc.cid}/stats/folders`, {
      headers: lc.staffHeaders,
      env: testEnv({ UNICOU_DB: stub, UNICOU_EXPORT_QUEUE: q }),
    });
    expect(res.status).toBe(202);
    expect(res.headers.get('Retry-After')).toBe('5');
    expect(sent).toEqual([expect.objectContaining({ type: 'stats_warm', routeId: 'stats-folders', courseId: lc.cid })]);
  });

  it('background computation returns the requested page, not always the first', async () => {
    const lc = await liveCourse(3);
    const first = await (
      await call('GET', `/courses/${lc.cid}/stats/students?limit=1`, { headers: lc.staffHeaders })
    ).json<{ results: { user_id: string }[]; next_cursor: string }>();
    const second = await (
      await call('GET', `/courses/${lc.cid}/stats/students?limit=1&cursor=${first.next_cursor}`, { headers: lc.staffHeaders })
    ).json<{ results: { user_id: string }[] }>();
    const bg = (await computeStatsRoute(env, 'stats-students', lc.cid, new URLSearchParams({ limit: '1', cursor: first.next_cursor }))) as {
      results: { user_id: string }[];
    };
    expect(bg.results.map((r) => r.user_id)).toEqual(second.results.map((r) => r.user_id));
    expect(bg.results[0]?.user_id).not.toBe(first.results[0]?.user_id);
  });
});
