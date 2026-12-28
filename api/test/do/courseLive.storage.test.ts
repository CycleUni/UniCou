/** SDD §8.4: DO storage schema, durability across eviction, monotonic lseq, idempotency expiry. */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { rawLiveStub } from '../../src/services/live/liveClient';
import { advance, checkIn, drainAlarms, evictDurableObject, liveCourse, openSheet } from '../helpers/live';

describe('CourseLive storage', () => {
  it('creates the SDD §8.4 tables', async () => {
    const lc = await liveCourse(0);
    const tables = await runInDurableObject(lc.stub, (_i, state) =>
      state.storage.sql
        .exec<{ name: string }>(
          `SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE '\\_%' ESCAPE '\\' AND name NOT LIKE 'sqlite%' ORDER BY name`,
        )
        .toArray()
        .map((r) => r.name),
    );
    expect(tables).toEqual(expect.arrayContaining(['events', 'idem', 'live_checkins', 'live_units', 'meta', 'status_outbox']));
  });

  it('accepted check-ins survive eviction (durable before the response)', async () => {
    const lc = await liveCourse(2);
    const s = await openSheet(lc);
    for (const st of lc.students) await checkIn(lc, st, s.id);
    try {
      await evictDurableObject(lc.stub);
    } catch {
      /* not running */
    }
    const rows = await runInDurableObject(rawLiveStub(env, lc.cid), (_i, state) =>
      state.storage.sql
        .exec<{ lseq: number; rev: number }>(`SELECT lseq, rev FROM live_checkins WHERE attendance_id = ? ORDER BY lseq`, s.id)
        .toArray(),
    );
    expect(rows.map((r) => r.rev)).toEqual([1, 1]);
    expect(rows[1]?.lseq ?? 0).toBeGreaterThan(rows[0]?.lseq ?? 0);
  });

  it('idempotency entries expire after IDEMPOTENCY_TTL', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc, { on_time_min: 1, late_min: 0 });
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await drainAlarms(lc.stub);
    advance(POLICY.IDEMPOTENCY_TTL + 1);
    await lc.stub.settle({ courseId: lc.cid });
    const n = await runInDurableObject(
      lc.stub,
      (_i, state) => state.storage.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM idem`).one().n,
    );
    expect(n).toBe(0);
  });

  it('a DO refuses to serve two different courses', async () => {
    const lc = await liveCourse(0);
    await lc.stub.rosterChanged({ courseId: lc.cid, batches: [] }); // binds the DO to its course
    let err: unknown = null;
    try {
      await lc.stub.rosterChanged({ courseId: crypto.randomUUID(), batches: [] });
    } catch (e) {
      err = e;
    }
    expect(String(err)).toMatch(/mismatch/);
  });
});
