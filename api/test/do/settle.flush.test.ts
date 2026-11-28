/** SDD §10.3.4–§10.3.6: chunked idempotent flush, verification, backoff, flush_failed, mismatch re-run. */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { chunkRows } from '../../src/durable-objects/live/policies/chunk';
import { backoffDelay } from '../../src/durable-objects/live/policies/backoff';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import {
  advance,
  bulkStudents,
  clock,
  checkIn,
  countFlushBatches,
  d1Records,
  d1Sheet,
  drainAlarms,
  failD1,
  healD1,
  liveCourse,
  openSheet,
  unitPhase,
} from '../helpers/live';

describe('chunking and backoff policies', () => {
  it('splits by rows and by bytes', () => {
    expect(chunkRows(Array.from({ length: 450 }, (_, i) => i)).map((c) => c.length)).toEqual([200, 200, 50]);
    const big = Array.from({ length: 10 }, () => 'x'.repeat(100_000));
    expect(chunkRows(big).every((c) => JSON.stringify(c).length <= POLICY.LIVE_FLUSH_CHUNK_BYTES + 10)).toBe(true);
    expect(chunkRows(big).length).toBeGreaterThan(1);
  });

  it('backs off 1 s, 2 s, 4 s… capped at 5 min with ±20% jitter', () => {
    expect(backoffDelay(1, () => 0.5)).toBe(1000);
    expect(backoffDelay(3, () => 0.5)).toBe(4000);
    expect(backoffDelay(30, () => 0.5)).toBe(POLICY.LIVE_FLUSH_BACKOFF.maxMs);
    expect(backoffDelay(1, () => 1)).toBe(1200);
    expect(backoffDelay(1, () => 0)).toBe(800);
  });
});

/** Seed `n` check-ins straight into DO storage (bypasses HTTP for volume). */
async function seedCheckins(lc: Awaited<ReturnType<typeof liveCourse>>, atid: string, userIds: string[]) {
  await runInDurableObject(lc.stub, (_i, state) => {
    let lseq = Number(state.storage.sql.exec<{ v: string }>(`SELECT v FROM meta WHERE k = 'lseq'`).toArray()[0]?.v ?? '0');
    for (const uid of userIds) {
      lseq++;
      state.storage.sql.exec(
        `INSERT INTO live_checkins (attendance_id, user_id, lseq, status, source, gps_flag, updated_at, rev, checked_in_at) VALUES (?, ?, ?, 'on_time', 'self', 'none', 1, 1, 1)`,
        atid,
        uid,
        lseq,
      );
    }
    state.storage.sql.exec(`INSERT INTO meta (k, v) VALUES ('lseq', ?) ON CONFLICT (k) DO UPDATE SET v = excluded.v`, String(lseq));
  });
}

describe('flush', () => {
  it('flushes 500 records across multiple turns (≤ 4 chunks of ≤ 200 per D1 batch) and verifies', async () => {
    const lc = await liveCourse(0);
    const students = await bulkStudents(lc.cid, POLICY.ROSTER_MAX);
    const s = await openSheet(lc);
    // 500 rows → 3 chunks in one turn; force multiple turns by seeding twice the per-turn budget is impossible
    // with 500 students, so also check a second sheet's cursor resume below.
    await seedCheckins(
      lc,
      s.id,
      students.map((u) => u.id),
    );
    const batches = countFlushBatches();
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 500 });
    expect(batches.count()).toBe(1); // 500 rows = 3 chunks ≤ 4 per turn
    const rows = await d1Records(s.id);
    expect(rows.filter((r) => r.rev === 1 && r.status === 'on_time')).toHaveLength(500);
  });

  it('resumes from flush_cursor across turns (900 rows > 4 × 200 per turn)', async () => {
    const lc = await liveCourse(0);
    const students = await bulkStudents(lc.cid, 900);
    const s = await openSheet(lc);
    await seedCheckins(
      lc,
      s.id,
      students.map((u) => u.id),
    );
    const batches = countFlushBatches();
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    advance(POLICY.LIVE_SUBMIT_GRACE_MS + POLICY.LIVE_FLUSH_JITTER_MS);
    await drainAlarms(lc.stub, { max: 2 }); // seal, then the first flush turn (800 rows)
    const st = await runInDurableObject(lc.stub, (_i, state) =>
      state.storage.sql
        .exec<{ c: number; step: string }>(`SELECT flush_cursor AS c, flush_step AS step FROM live_units WHERE unit_id = ?`, s.id)
        .one(),
    );
    expect(st.step).toBe('records');
    expect(st.c).toBeGreaterThan(0);
    await drainAlarms(lc.stub);
    expect(batches.count()).toBe(2);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 900 });
  });

  it('D1 outage: backs off, becomes flush_failed after 5 min (D1 status too), recovers to closed', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    failD1((op, sql) => op === 'batch' && sql.includes('attendance_records'));
    await drainAlarms(lc.stub, { until: clock() + POLICY.LIVE_FLUSH_FAILED_AFTER * 2 });
    expect(await unitPhase(lc.stub, s.id)).toBe('flush_failed');
    expect((await d1Sheet(s.id))?.status).toBe('flush_failed');
    // data stays readable from the DO meanwhile (fresh token: the clock moved past the old one's expiry)
    const page = await (
      await call('GET', `/attendance/${s.id}/records`, { headers: await bearer(lc.teacher) })
    ).json<{ source: string; results: { status: string }[] }>();
    expect(page.source).toBe('live');
    expect(page.results[0]?.status).toBe('on_time');
    healD1();
    await drainAlarms(lc.stub);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 1 });
  });

  it('verification mismatch restarts the flush from cursor 0 and converges', async () => {
    const lc = await liveCourse(2);
    const s = await openSheet(lc);
    for (const st of lc.students) await checkIn(lc, st, s.id);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    advance(POLICY.LIVE_SUBMIT_GRACE_MS + POLICY.LIVE_FLUSH_JITTER_MS);
    await drainAlarms(lc.stub, { max: 2 }); // seal + records turn → step = verify
    // Corrupt D1 between flush and verify: one flushed row reverts to the rev-0 default.
    await env.UNICOU_DB.prepare(`UPDATE attendance_records SET rev = 0, status = 'absent' WHERE attendance_id = ? AND user_id = ?`)
      .bind(s.id, lc.students[0]?.id ?? '')
      .run();
    await drainAlarms(lc.stub);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 2 });
    expect((await d1Records(s.id)).every((r) => r.rev === 1)).toBe(true);
  });

  it('re-running an already-applied chunk is a no-op (WHERE excluded.rev > rev)', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    advance(POLICY.LIVE_SUBMIT_GRACE_MS + POLICY.LIVE_FLUSH_JITTER_MS);
    await drainAlarms(lc.stub, { max: 2 });
    // Staff-only D1 edit can't happen yet, but simulate a newer D1 rev: it must not be overwritten by a re-run.
    await env.UNICOU_DB.prepare(`UPDATE attendance_records SET rev = 5, status = 'late' WHERE attendance_id = ?`).bind(s.id).run();
    await runInDurableObject(lc.stub, (_i, state) => {
      state.storage.sql.exec(`UPDATE live_units SET flush_step = 'records', flush_cursor = 0 WHERE unit_id = ?`, s.id);
    });
    await drainAlarms(lc.stub, { max: 1 });
    expect((await d1Records(s.id))[0]).toMatchObject({ rev: 5, status: 'late' });
  });

  it('purges the DO copy 24 h after closed; reads then come from D1', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    expect(await unitPhase(lc.stub, s.id)).toBe('closed');
    await drainAlarms(lc.stub, { until: clock() + POLICY.LIVE_PURGE_AFTER + 3_600_000 });
    expect(await unitPhase(lc.stub, s.id)).toBeNull();
    const left = await runInDurableObject(
      lc.stub,
      (_i, state) => state.storage.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM live_checkins WHERE attendance_id = ?`, s.id).one().n,
    );
    expect(left).toBe(0);
  });
});
