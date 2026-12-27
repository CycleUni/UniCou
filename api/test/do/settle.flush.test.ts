import { d1 } from '../pg';
/** SDD §10.3.4–§10.3.6: chunked idempotent flush, verification, backoff, flush_failed, mismatch re-run. */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it, onTestFinished } from 'vitest';
import { chunkRows } from '../../src/durable-objects/live/policies/chunk';
import type { ActivityConfig } from '../../src/durable-objects/live/units/activity';
import { backoffDelay, flushJitter } from '../../src/durable-objects/live/policies/backoff';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import {
  advance,
  answer,
  bulkStudents,
  clock,
  checkIn,
  countFlushBatches,
  createQuestion,
  d1Activity,
  d1Records,
  d1Sheet,
  drainAlarms,
  evictDurableObject,
  failD1,
  healD1,
  liveCourse,
  openSheet,
  opt,
  playQuestion,
  unitPhase,
  type LiveCourse,
  type Question,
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

  it('flush jitter scales with the load sealing at once, clamped to [cap/4, 4×cap]', () => {
    const cap = POLICY.LIVE_FLUSH_JITTER_MS;
    expect(flushJitter(() => 0.999, 0.5)).toBe(Math.floor(0.999 * cap * 0.5));
    expect(flushJitter(() => 0.999, 0)).toBe(Math.floor(0.999 * cap * 0.25));
    expect(flushJitter(() => 0.999, 100)).toBe(Math.floor(0.999 * cap * 4));
    expect(flushJitter(() => 0)).toBe(0);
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
  it('flushes 500 records and verifies in one combined batch (≤ 800 rows: chunks + verify together)', async () => {
    const lc = await liveCourse(0);
    const students = await bulkStudents(lc.cid, 500);
    const s = await openSheet(lc); // 500 rows → 3 chunks, under the combined cap, so one batch closes it
    await seedCheckins(
      lc,
      s.id,
      students.map((u) => u.id),
    );
    const batches = countFlushBatches();
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 500 });
    expect(batches.count()).toBe(1); // one combined batch, not a flush turn plus a verify turn
    const rows = await d1Records(s.id);
    expect(rows.filter((r) => r.rev === 1 && r.status === 'on_time')).toHaveLength(500);
  });

  it('keeps flushing inside one evaluate past one batch (900 rows: 800-row batch, then combined remainder)', async () => {
    const lc = await liveCourse(0);
    const students = await bulkStudents(lc.cid, 900);
    const s = await openSheet(lc);
    await seedCheckins(
      lc,
      s.id,
      students.map((u) => u.id),
    );
    const batches = countFlushBatches();
    // No class is larger than the real cap: a smaller one stands in for it.
    const policy = POLICY as { LIVE_FLUSH_COMBINED_MAX_ROWS: number };
    const cap = policy.LIVE_FLUSH_COMBINED_MAX_ROWS;
    policy.LIVE_FLUSH_COMBINED_MAX_ROWS = 800;
    onTestFinished(() => void (policy.LIVE_FLUSH_COMBINED_MAX_ROWS = cap));
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    // Manual close: no jitter, so the grace alarm seals and flushes in the same evaluate — one alarm total.
    expect(await drainAlarms(lc.stub, { max: 1 })).toBe(1);
    expect(batches.count()).toBe(2); // 4 chunks of 200, then the last 100 combined with verify
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 900 });
  });

  it('a manual close settles on the grace alarm alone (no flush jitter)', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    advance(POLICY.LIVE_SUBMIT_GRACE_MS); // grace only; the old 0–3 s jitter would still be pending
    await drainAlarms(lc.stub, { max: 1 });
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 1, close_reason: 'manual' });
  });

  it('an activity close flushes submissions + responses + verify in one batch and closes on the grace alarm', async () => {
    const lc = await liveCourse(2);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    for (const st of lc.students) await answer(st, q, { options: [opt(q, 'B')] });
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    advance(POLICY.LIVE_SUBMIT_GRACE_MS);
    await drainAlarms(lc.stub, { max: 1 });
    const row = await d1
      .prepare(`SELECT status, response_count, submission_count, close_reason FROM activities WHERE id = ?`)
      .bind(q.id)
      .first<{ status: string; response_count: number; submission_count: number; close_reason: string }>();
    expect(row).toMatchObject({ status: 'closed', response_count: 2, submission_count: 2, close_reason: 'manual' });
  });

  it.each([
    { students: 60, items: 20, transactions: 1 },
    { students: 300, items: 50, transactions: 'several' },
  ])(
    'an exam of $students papers with $items answers each settles in $transactions transaction(s)',
    async ({ students, items, transactions }) => {
      const lc = await liveCourse(0);
      const people = await bulkStudents(lc.cid, students);
      const q = await createQuestion(lc, {
        kind: 'exam',
        duration_sec: 3600,
        items: Array.from({ length: items }, () => ({
          type: 'single',
          prompt: 'q',
          points: 1,
          options: [{ label: 'A', is_correct: true }, { label: 'B' }],
        })),
      });
      await playQuestion(lc, q);
      await runInDurableObject(lc.stub, (_i, state) => {
        const { sql } = state.storage;
        let lseq = Number(sql.exec<{ v: string }>(`SELECT v FROM meta WHERE k = 'lseq'`).toArray()[0]?.v ?? '0');
        for (const { id } of people) {
          const sub = crypto.randomUUID();
          sql.exec(
            `INSERT INTO live_submissions (activity_id, run_no, respondent_key, id, lseq, user_id, status, started_at, submitted_at, rev) VALUES (?, 1, ?, ?, ?, ?, 'submitted', 1, 1, 1)`,
            ...[q.id, `u:${id}`, sub, ++lseq, id],
          );
          for (const item of q.items)
            sql.exec(
              `INSERT INTO live_answers (item_id, run_no, respondent_key, activity_id, id, submission_id, lseq, user_id, answer_json, is_correct, submitted_at, rev, score) VALUES (?, 1, ?, ?, ?, ?, ?, ?, ?, 1, 1, 1, 1)`,
              ...[item.id, `u:${id}`, q.id, crypto.randomUUID(), sub, ++lseq, id, JSON.stringify({ options: [item.options[0]?.id] })],
            );
        }
        sql.exec(`INSERT INTO meta (k, v) VALUES ('lseq', ?) ON CONFLICT (k) DO UPDATE SET v = excluded.v`, String(lseq));
      });
      await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
      let writing = 0;
      failD1((op, sql) => {
        if (op === 'batch' && /insert into "(submissions|responses)"/i.test(sql)) writing++;
        return false;
      });
      await drainAlarms(lc.stub);
      healD1();
      if (transactions === 1) expect(writing).toBe(1);
      else expect(writing).toBeGreaterThan(5);
      const rows = students * items;
      const row = await d1.prepare(`SELECT status, response_count, submission_count FROM activities WHERE id = ?`).bind(q.id).first();
      expect(row).toEqual({ status: 'closed', response_count: rows, submission_count: students });
      const totals = await d1
        .prepare(`SELECT COUNT(*) AS papers, SUM(total_score) AS total FROM submissions WHERE activity_id = ? AND status = 'graded'`)
        .bind(q.id)
        .first();
      expect(totals).toEqual({ papers: students, total: rows });
    },
    120_000,
  );

  it('D1 outage: backs off, becomes flush_failed after 5 min (D1 status too), recovers to closed', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    failD1((op, sql) => op === 'batch' && /insert into "attendance_records"/i.test(sql)); // the write only: pages still read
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
    await drainAlarms(lc.stub); // settled in one combined batch
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 2 });
    // Rewind to just before verify with one flushed row corrupted back to the rev-0 default: the verify
    // counts no longer match the seal, so the flush restarts from cursor 0 and re-upserts it.
    await d1
      .prepare(`UPDATE attendance_records SET rev = 0, status = 'absent' WHERE attendance_id = ? AND user_id = ?`)
      .bind(s.id, lc.students[0]?.id ?? '')
      .run();
    await d1.prepare(`UPDATE attendance_sessions SET status = 'flushing', flushed_at = NULL WHERE id = ?`).bind(s.id).run();
    await runInDurableObject(lc.stub, (_i, state) => {
      state.storage.sql.exec(
        `UPDATE live_units SET phase = 'flushing', flush_step = 'verify', flush_cursor = 0, next_retry_at = 0, purge_after = NULL WHERE unit_id = ?`,
        s.id,
      );
    });
    await lc.stub.settle({ courseId: lc.cid, unitId: s.id, kind: 'attendance' }); // verify mismatches, backs off
    advance(2_000);
    await lc.stub.settle({ courseId: lc.cid, unitId: s.id, kind: 'attendance' }); // re-flush from cursor 0, verifies
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 2 });
    expect((await d1Records(s.id)).every((r) => r.rev === 1)).toBe(true);
  });

  it('re-running an already-applied chunk is a no-op (WHERE excluded.rev > rev)', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    // Staff-only D1 edit can't happen yet, but simulate a newer D1 rev: it must not be overwritten by a re-run.
    await d1.prepare(`UPDATE attendance_records SET rev = 5, status = 'late' WHERE attendance_id = ?`).bind(s.id).run();
    await d1.prepare(`UPDATE attendance_sessions SET status = 'flushing', flushed_at = NULL WHERE id = ?`).bind(s.id).run();
    await runInDurableObject(lc.stub, (_i, state) => {
      state.storage.sql.exec(
        `UPDATE live_units SET phase = 'flushing', flush_step = 'records', flush_cursor = 0, next_retry_at = 0, purge_after = NULL WHERE unit_id = ?`,
        s.id,
      );
    });
    await lc.stub.settle({ courseId: lc.cid, unitId: s.id, kind: 'attendance' });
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

/** What the database holds of a run: who chose which option, at which revision. */
async function d1Answers(q: Question) {
  const { results } = await d1
    .prepare(`SELECT user_id, answer_json, rev FROM responses WHERE activity_id = ? AND run_no = 1`)
    .bind(q.id)
    .all<{ user_id: string; answer_json: string; rev: number }>();
  return new Map(results.map((r) => [r.user_id, { options: (JSON.parse(r.answer_json) as { options: string[] }).options, rev: r.rev }]));
}

/** A question the first students answered A, B, C, D, A…; `expected` is what must reach the database. */
async function answered(n: number) {
  const lc = await liveCourse(n);
  const q = await createQuestion(lc, { allow_revise: true });
  await playQuestion(lc, q);
  const expected = new Map<string, { options: string[]; rev: number }>();
  for (const [i, st] of lc.students.entries()) {
    const options = [opt(q, 'ABCD'[i % 4] ?? 'A')];
    expect((await answer(st, q, { options })).status).toBe(200);
    expected.set(st.id, { options, rev: 1 });
  }
  return { lc, q, expected };
}

const closeQuestion = async (lc: LiveCourse, q: Question) => {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
};

/** The settled activity as it was just before its verify, for a database that lost something since. */
async function rewindToVerify(lc: LiveCourse, q: Question) {
  await d1.prepare(`UPDATE activities SET status = 'flushing', flushed_at = NULL WHERE id = ?`).bind(q.id).run();
  await runInDurableObject(lc.stub, (_i, state) => {
    state.storage.sql.exec(
      `UPDATE live_units SET phase = 'flushing', flush_step = 'verify', flush_cursor = 0, next_retry_at = 0, purge_after = NULL WHERE unit_id = ?`,
      q.id,
    );
  });
}

describe('flush of answers', () => {
  it('D1 outage: the answers wait in the object through flush_failed, and every one arrives as it was given', async () => {
    const { lc, q, expected } = await answered(3);
    await closeQuestion(lc, q);
    failD1((op, sql) => op === 'batch' && /insert into "responses"/i.test(sql));
    await drainAlarms(lc.stub, { until: clock() + POLICY.LIVE_FLUSH_FAILED_AFTER * 2 });
    expect(await unitPhase(lc.stub, q.id)).toBe('flush_failed');
    expect(await d1Activity(q.id)).toMatchObject({ status: 'flush_failed', response_count: null });
    expect((await d1Answers(q)).size).toBe(0);
    healD1();
    await drainAlarms(lc.stub);
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', response_count: 3, submission_count: 3 });
    expect(await d1Answers(q)).toEqual(expected);
  });

  it('a restart after the papers but before the answers: the answers are read from their start', async () => {
    const { lc, q, expected } = await answered(5);
    // A class this small goes in one batch: a smaller cap makes papers and answers separate ones, as for a large exam.
    const policy = POLICY as { LIVE_FLUSH_COMBINED_MAX_ROWS: number };
    const cap = policy.LIVE_FLUSH_COMBINED_MAX_ROWS;
    policy.LIVE_FLUSH_COMBINED_MAX_ROWS = 4;
    onTestFinished(() => void (policy.LIVE_FLUSH_COMBINED_MAX_ROWS = cap));
    await closeQuestion(lc, q);
    failD1((op, sql) => op === 'batch' && /insert into "responses"/i.test(sql));
    await drainAlarms(lc.stub, { max: 1 });
    const papers = await d1.prepare(`SELECT COUNT(*) AS n FROM submissions WHERE activity_id = ?`).bind(q.id).first<{ n: number }>();
    expect([papers?.n, (await d1Answers(q)).size]).toEqual([5, 0]);
    await evictDurableObject(lc.stub);
    healD1();
    await drainAlarms(lc.stub);
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', response_count: 5, submission_count: 5 });
    expect(await d1Answers(q)).toEqual(expected);
  });

  it('an older version of an answer in the database is noticed before the activity counts as closed', async () => {
    const { lc, q, expected } = await answered(2);
    const [a = lc.teacher] = lc.students;
    expect((await answer(a, q, { options: [opt(q, 'D')] })).status).toBe(200);
    expected.set(a.id, { options: [opt(q, 'D')], rev: 2 });
    await closeQuestion(lc, q);
    await drainAlarms(lc.stub);
    await d1
      .prepare(`UPDATE responses SET rev = 1, answer_json = ? WHERE activity_id = ? AND user_id = ?`)
      .bind(JSON.stringify({ options: [opt(q, 'A')] }), q.id, a.id)
      .run();
    await rewindToVerify(lc, q);
    await lc.stub.settle({ courseId: lc.cid, unitId: q.id, kind: 'activity' });
    expect(await d1Activity(q.id)).toMatchObject({ status: 'flushing' });
    advance(2_000); // past the first backoff
    await lc.stub.settle({ courseId: lc.cid, unitId: q.id, kind: 'activity' });
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', response_count: 2 });
    expect(await d1Answers(q)).toEqual(expected);
  });

  it('a paper handed in blank is missed too: it has no answer whose absence would tell', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await createQuestion(lc, { kind: 'exam' }, { points: 1 });
    await playQuestion(lc, q);
    const sent = await call('POST', `/activities/${q.id}/submission`, {
      body: { answers: [] },
      headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(sent.status).toBe(200);
    await closeQuestion(lc, q);
    await drainAlarms(lc.stub);
    await d1.prepare(`DELETE FROM submissions WHERE activity_id = ?`).bind(q.id).run();
    await rewindToVerify(lc, q);
    await lc.stub.settle({ courseId: lc.cid, unitId: q.id, kind: 'activity' });
    advance(2_000);
    await lc.stub.settle({ courseId: lc.cid, unitId: q.id, kind: 'activity' });
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', response_count: 0, submission_count: 1 });
    const papers = await d1.prepare(`SELECT user_id FROM submissions WHERE activity_id = ?`).bind(q.id).all<{ user_id: string }>();
    expect(papers.results).toEqual([{ user_id: s.id }]);
  });
});

describe('settling intents (delete/reset asked for while closing)', () => {
  it('delete attendance while closing: accepted at once, soft-deleted behind the verify, records kept', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    expect(await unitPhase(lc.stub, s.id)).toBe('closing');
    const del = await call('DELETE', `/attendance/${s.id}`, { headers: lc.staffHeaders });
    expect(del.status).toBe(204);
    // Not deleted yet: the flush has not verified, and the accepted check-in is still on its way to D1.
    const before = await d1
      .prepare(`SELECT status, deleted_at FROM attendance_sessions WHERE id = ?`)
      .bind(s.id)
      .first<{ status: string; deleted_at: number | null }>();
    expect(before?.deleted_at).toBeNull();
    await drainAlarms(lc.stub);
    const after = await d1
      .prepare(`SELECT status, deleted_at, record_count FROM attendance_sessions WHERE id = ?`)
      .bind(s.id)
      .first<{ status: string; deleted_at: number | null; record_count: number }>();
    expect(after).toMatchObject({ status: 'closed', record_count: 1 });
    expect(after?.deleted_at).not.toBeNull();
    expect((await d1Records(s.id)).some((r) => r.rev === 1)).toBe(true);
  });

  it('delete attendance while still open is refused', async () => {
    const lc = await liveCourse(0);
    const s = await openSheet(lc);
    const del = await call('DELETE', `/attendance/${s.id}`, { headers: lc.staffHeaders });
    expect(del.status).not.toBe(204);
    expect(await unitPhase(lc.stub, s.id)).toBe('open');
  });

  it('reset while closing: accepted at once, applied behind the verify as the next run', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await answer(lc.students[0] ?? lc.teacher, q, { options: [opt(q, 'B')] });
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    expect(await unitPhase(lc.stub, q.id)).toBe('closing');
    const res = await call('POST', `/activities/${q.id}/reset`, { headers: lc.staffHeaders });
    expect(res.status).toBe(200);
    // Still the settling run in the response; the reset lands when the flush verifies.
    expect(await res.json()).toMatchObject({ status: 'closing', run_no: 1 });
    await drainAlarms(lc.stub);
    expect(await d1Activity(q.id)).toMatchObject({ status: 'ready', run_no: 2 });
  });

  it('delete activity while closing: accepted at once, soft-deleted behind the verify', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    const del = await call('DELETE', `/activities/${q.id}`, { headers: lc.staffHeaders });
    expect(del.status).toBe(204);
    await drainAlarms(lc.stub);
    const row = await d1
      .prepare(`SELECT status, deleted_at FROM activities WHERE id = ?`)
      .bind(q.id)
      .first<{ status: string; deleted_at: number | null }>();
    expect(row?.status).toBe('closed');
    expect(row?.deleted_at).not.toBeNull();
  });

  const ask = (lc: LiveCourse, q: Question, what: 'reset' | 'delete') =>
    what === 'reset'
      ? call('POST', `/activities/${q.id}/reset`, { headers: lc.staffHeaders })
      : call('DELETE', `/activities/${q.id}`, { headers: lc.staffHeaders });
  const rowOf = (q: Question) =>
    d1
      .prepare(`SELECT status, run_no, deleted_at IS NOT NULL AS deleted FROM activities WHERE id = ?`)
      .bind(q.id)
      .first<{ status: string; run_no: number; deleted: number | boolean }>();

  it.each(['reset', 'delete'] as const)('a %s the database refuses is done later, across a restart, and loses no answer', async (what) => {
    const { lc, q, expected } = await answered(2);
    await closeQuestion(lc, q);
    expect((await ask(lc, q, what)).ok).toBe(true);
    // The write of the request alone fails (only a reset drops the class end from the settings); the settle lands.
    failD1((_op, sql) => (what === 'reset' ? sql.includes(`- 'latest_end_at'`) : /set .*"deleted_at" = /i.test(sql)));
    await drainAlarms(lc.stub, { max: 1 });
    const before = await rowOf(q);
    expect([before?.status, before?.run_no, Boolean(before?.deleted)]).toEqual(['closed', 1, false]);
    await evictDurableObject(lc.stub);
    healD1();
    await drainAlarms(lc.stub);
    const after = await rowOf(q);
    expect([after?.status, after?.run_no, Boolean(after?.deleted)]).toEqual(what === 'reset' ? ['ready', 2, false] : ['closed', 1, true]);
    expect(await d1Answers(q)).toEqual(expected);
  });

  it.each(['reset', 'delete'] as const)('a %s still owed is done before the activity opens again, never to the next run', async (what) => {
    const { lc, q, expected } = await answered(1);
    await closeQuestion(lc, q);
    expect((await ask(lc, q, what)).ok).toBe(true);
    const only = (_op: string, sql: string) => (what === 'reset' ? sql.includes(`- 'latest_end_at'`) : /set .*"deleted_at" = /i.test(sql));
    failD1(only);
    await drainAlarms(lc.stub, { max: 1 });
    const open = () => call('POST', `/activities/${q.id}/open`, { body: {}, headers: lc.staffHeaders });
    // Not possible yet: nothing opens, and the request is still owed.
    const refused = await open();
    expect([refused.status, await errCode(refused)]).toEqual([409, 'live.errSettling']);
    expect((await rowOf(q))?.status).toBe('closed');
    healD1();
    // Possible again: it is done now, not at its next turn, and the one after opens what is left.
    expect((await open()).status).toBe(409);
    const next = await open();
    expect(next.status).toBe(what === 'reset' ? 200 : 404);
    const [st = lc.teacher] = lc.students;
    if (what === 'reset') {
      expect(await next.json()).toMatchObject({ run_no: 2 });
      expect((await answer(st, q, { options: [opt(q, 'D')] })).status).toBe(200);
      await closeQuestion(lc, q);
    }
    await drainAlarms(lc.stub);
    const row = await rowOf(q);
    expect([row?.status, row?.run_no, Boolean(row?.deleted)]).toEqual(what === 'reset' ? ['closed', 2, false] : ['closed', 1, true]);
    expect(await d1Answers(q)).toEqual(expected);
  });

  it('a delete that arrives just after the question was cleared deletes it: it is not owed for ever', async () => {
    const { lc, q } = await answered(1);
    await closeQuestion(lc, q);
    await drainAlarms(lc.stub);
    expect((await ask(lc, q, 'reset')).ok).toBe(true);
    expect((await rowOf(q))?.status).toBe('ready');
    // The request read the activity while it was still settling.
    expect((await lc.stub.requestDeleteUnit({ courseId: lc.cid, unitId: q.id, kind: 'activity' })).ok).toBe(true);
    await drainAlarms(lc.stub);
    const row = await rowOf(q);
    expect([row?.status, row?.run_no, Boolean(row?.deleted)]).toEqual(['ready', 2, true]);
  });

  it('a reset whose reply comes late leaves the run that opened meanwhile alone', async () => {
    const { lc, q } = await answered(1);
    await closeQuestion(lc, q);
    await drainAlarms(lc.stub);
    // The request of run 1 is still waiting for its reply; the reset itself landed and run 2 is open.
    const intent = { type: 'reset', course_id: lc.cid, run_no: 1, next_at: 0, attempts: 0 };
    let reply = (_ok: boolean) => {};
    let late = Promise.resolve();
    await runInDurableObject(lc.stub, (object) => {
      const o = object as unknown as {
        applyReset: () => Promise<boolean>;
        applyIntent: (id: string, i: typeof intent, t: number) => Promise<void>;
      };
      const real = o.applyReset;
      o.applyReset = () => new Promise((done) => (reply = done));
      late = o.applyIntent(q.id, intent, clock());
      o.applyReset = real;
    });
    expect((await ask(lc, q, 'reset')).ok).toBe(true);
    const next = await call('POST', `/activities/${q.id}/open`, { body: {}, headers: lc.staffHeaders });
    expect(await next.json()).toMatchObject({ run_no: 2 });
    await runInDurableObject(lc.stub, async () => {
      reply(true);
      await late;
    });
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
  });

  it('a reset still owed is done before a make-up reopens the exam', async () => {
    const lc = await liveCourse(1);
    const [st = lc.teacher] = lc.students;
    const q = await createQuestion(lc, { kind: 'exam' }, { points: 1 });
    await playQuestion(lc, q);
    await closeQuestion(lc, q);
    expect((await ask(lc, q, 'reset')).ok).toBe(true);
    failD1((_op, sql) => sql.includes(`- 'latest_end_at'`));
    await drainAlarms(lc.stub, { max: 1 });
    const t = clock();
    const makeup = {
      ...{ courseId: lc.cid, activityId: q.id, runNo: 1, config: {} as ActivityConfig, userIds: [st.id], windows: [] },
      ...{ generalEndedAt: t, openedAt: t, endsAt: t + 60_000 },
    };
    expect(await lc.stub.openMakeup(makeup)).toMatchObject({ ok: false, code: 'live.errSettling' });
    healD1();
    expect(await lc.stub.openMakeup(makeup)).toMatchObject({ ok: false, code: 'live.errSettling' });
    const row = await rowOf(q);
    expect([row?.status, row?.run_no]).toEqual(['ready', 2]);
  });

  it.each([
    ['reset', 'delete', ['closed', 1, true]],
    ['delete', 'reset', ['ready', 2, false]],
  ] as const)('a %s and then a %s while closing: only the later one is done', async (first, then, end) => {
    const { lc, q } = await answered(1);
    await closeQuestion(lc, q);
    expect((await ask(lc, q, first)).ok).toBe(true);
    expect((await ask(lc, q, then)).ok).toBe(true);
    await drainAlarms(lc.stub);
    const row = await rowOf(q);
    expect([row?.status, row?.run_no, Boolean(row?.deleted)]).toEqual(end);
  });
});
