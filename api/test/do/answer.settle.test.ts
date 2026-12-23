import { d1 } from '../pg';
/** SDD §17.1 concurrency: 300 parallel answers → DO 300, D1 0 while open; after settle D1 300, closed, response_count 300. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { signJwt } from '../../src/lib/jwt';
import { nowSeconds } from '../../src/lib/time';
import { unwrap } from '../../src/services/live/liveClient';
import { call } from '../helpers/app';
import { bulkStudents, createQuestion, d1Activity, drainAlarms, liveCourse, opt, playQuestion } from '../helpers/live';

describe('300 concurrent answers', () => {
  it('accepts each exactly once and settles to exactly 300 responses', async () => {
    const lc = await liveCourse(0);
    const students = await bulkStudents(lc.cid, 300);
    const q = await createQuestion(lc);
    await playQuestion(lc, q, { duration_sec: 60 });
    const tokens = await Promise.all(
      students.map((u) => signJwt(env.SECRET_KEY, 'access', u.id, { auth_time: nowSeconds(), fam: 'f', tv: 0 }, { ttlSeconds: 900 })),
    );
    const labels = ['A', 'B', 'C', 'D'];
    const keys = students.map(() => crypto.randomUUID());
    const send = (i: number) =>
      call('POST', `/activities/${q.id}/responses`, {
        body: { item_id: q.items[0]?.id, answer: { options: [opt(q, labels[i % 4] ?? 'A')] } },
        headers: { Authorization: `Bearer ${tokens[i] ?? ''}`, 'Idempotency-Key': keys[i] ?? '' },
        browser: false,
      });
    // Without Hyperdrive's queue, the local Postgres (100 connections) turns some away: 503, which the App sends again with the same key.
    let left = students.map((_, i) => i);
    for (let round = 0; left.length > 0 && round < 10; round++) {
      const res = await Promise.all(left.map(async (i) => ({ i, status: (await send(i)).status })));
      expect(res.filter((r) => r.status !== 200 && r.status !== 503)).toEqual([]);
      left = res.filter((r) => r.status === 503).map((r) => r.i);
    }
    expect(left).toEqual([]);
    await Promise.all(students.map((_, i) => send(i))); // client retries with the same key

    const live = unwrap(await lc.stub.readActivity({ courseId: lc.cid, activityId: q.id, view: 'stats' }));
    expect(!live.gone && live.view === 'stats' ? live.stats.answered_count : -1).toBe(300);
    expect(!live.gone && live.view === 'stats' ? live.stats.items[0]?.correct_count : -1).toBe(75);
    const during = await d1.prepare(`SELECT COUNT(*) AS n FROM responses WHERE activity_id = ?`).bind(q.id).first<{ n: number }>();
    expect(during?.n).toBe(0);

    await drainAlarms(lc.stub); // timer → closing → flushing → closed
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', response_count: 300, submission_count: 300 });
    const after = await d1
      .prepare(`SELECT COUNT(*) AS n, COUNT(DISTINCT user_id) AS u FROM responses WHERE activity_id = ?`)
      .bind(q.id)
      .first<{ n: number; u: number }>();
    expect(after).toEqual({ n: 300, u: 300 });
  });
});
