import { d1 } from '../pg';
/** SDD §17.1 concurrency: 300 parallel check-ins → DO counts 300, D1 untouched while open, 300 after settle. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { signJwt } from '../../src/lib/jwt';
import { nowSeconds } from '../../src/lib/time';
import { call } from '../helpers/app';
import { unwrap } from '../../src/services/live/liveClient';
import { bulkStudents, closeAndSettle, d1Sheet, liveCourse, openSheet } from '../helpers/live';

describe('300 concurrent check-ins', () => {
  it('accepts every one exactly once and settles to exactly 300 rows', async () => {
    const lc = await liveCourse(0);
    const students = await bulkStudents(lc.cid, 300);
    const s = await openSheet(lc);
    const tokens = await Promise.all(
      students.map((u) => signJwt(env.SECRET_KEY, 'access', u.id, { auth_time: nowSeconds(), fam: 'f', tv: 0 }, { ttlSeconds: 900 })),
    );
    const keys = students.map(() => crypto.randomUUID());
    const send = (i: number) =>
      call('POST', `/attendance/${s.id}/check-in`, {
        body: {},
        headers: { Authorization: `Bearer ${tokens[i] ?? ''}`, 'Idempotency-Key': keys[i] ?? '' },
        browser: false,
      });

    const results = await Promise.all(students.map((_, i) => send(i)));
    expect(results.map((r) => r.status).filter((st) => st !== 200)).toEqual([]);
    // Every client retries once with the same key (e.g. a timeout): no duplicates.
    const retries = await Promise.all(students.map((_, i) => send(i)));
    expect(retries.every((r) => r.headers.get('Idempotent-Replayed') === 'true')).toBe(true);

    const live = unwrap(await lc.stub.readAttendance({ courseId: lc.cid, attendanceId: s.id }));
    expect(live.gone ? null : live.counts.on_time).toBe(300);
    const during = await d1
      .prepare(`SELECT COUNT(*) AS n FROM attendance_records WHERE attendance_id = ? AND rev >= 1`)
      .bind(s.id)
      .first<{ n: number }>();
    expect(during?.n).toBe(0); // nothing reaches D1 while open

    await closeAndSettle(lc, s.id);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 300 });
    const after = await d1
      .prepare(`SELECT COUNT(*) AS n, SUM(rev) AS s FROM attendance_records WHERE attendance_id = ? AND rev >= 1`)
      .bind(s.id)
      .first<{ n: number; s: number }>();
    expect(after).toEqual({ n: 300, s: 300 });
  });
});
