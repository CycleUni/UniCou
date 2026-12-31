import { d1 } from '../pg';
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { consistencyCheck } from '../../src/jobs/consistency';
import { uuidv7 } from '../../src/lib/ids';
import { POLICY } from '../../src/lib/policy';
import {
  answer,
  checkIn,
  clock,
  closeAndSettle,
  createQuestion,
  d1Activity,
  drainAlarms,
  liveCourse,
  openSheet,
  opt,
  playQuestion,
} from '../helpers/live';

describe('daily consistency check', () => {
  it('passes for correctly settled sheets and reports record_count drift and units stuck past their cap', async () => {
    const lc = await liveCourse(2);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await closeAndSettle(lc, s.id);
    let r = await consistencyCheck(env);
    expect(r.mismatches).not.toContain(s.id);

    await d1
      .prepare(`UPDATE attendance_records SET rev = 2 WHERE attendance_id = ? AND user_id = ?`)
      .bind(s.id, lc.students[1]?.id ?? '')
      .run();
    const stuck = uuidv7();
    const old = Date.now() - 24 * 3_600_000;
    await d1
      .prepare(
        `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, opened_at, closes_at, status_changed_at, created_by, created_at)
       VALUES (?, ?, 'Stuck', 'quick', 'closing', 3, 5, ?, ?, ?, ?, ?)`,
      )
      .bind(stuck, (await liveCourse(0)).cid, old, old, old, lc.teacher.id, old)
      .run();
    r = await consistencyCheck(env);
    expect(r.mismatches).toContain(s.id);
    expect(r.overdue).toContain(stuck);
  });

  it('checks manual sheets too', async () => {
    const lc = await liveCourse(2);
    const s = await openSheet(lc, { mode: 'manual' });
    expect((await consistencyCheck(env)).mismatches).not.toContain(s.id);
    await d1.prepare(`UPDATE attendance_sessions SET record_count = 1 WHERE id = ?`).bind(s.id).run();
    expect((await consistencyCheck(env)).mismatches).toContain(s.id);
  });

  it('checks closed activities: D1 responses of the current run must equal response_count', async () => {
    const lc = await liveCourse(2);
    const q = await createQuestion(lc);
    await playQuestion(lc, q, { duration_sec: 60 });
    const [s0, s1] = lc.students;
    if (!s0 || !s1) throw new Error('need 2 students');
    expect((await answer(s0, q, { options: [opt(q, 'B')] })).status).toBe(200);
    expect((await answer(s1, q, { options: [opt(q, 'A')] })).status).toBe(200);
    await drainAlarms(lc.stub);
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', response_count: 2 });

    let r = await consistencyCheck(env);
    expect(r.mismatches).not.toContain(q.id);

    // A response lost after settlement: D1 now holds 1 row while response_count still says 2.
    await d1.prepare(`DELETE FROM responses WHERE activity_id = ? AND user_id = ?`).bind(q.id, s1.id).run();
    r = await consistencyCheck(env);
    expect(r.mismatches).toContain(q.id);
  });

  it('checks submission_count too: drift there is reported even when response_count still matches', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await playQuestion(lc, q, { duration_sec: 60 });
    const [s0] = lc.students;
    if (!s0) throw new Error('need 1 student');
    expect((await answer(s0, q, { options: [opt(q, 'A')] })).status).toBe(200);
    await drainAlarms(lc.stub);
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', response_count: 1, submission_count: 1 });
    expect((await consistencyCheck(env)).mismatches).not.toContain(q.id);

    // responses rows reference their submission, so model the drift on the sealed side instead.
    await d1.prepare(`UPDATE activities SET submission_count = 2 WHERE id = ?`).bind(q.id).run();
    expect((await consistencyCheck(env)).mismatches).toContain(q.id);
  });

  it('counts peer activities in peer_reviews: rows = response_count, distinct reviewers = submission_count', async () => {
    const lc = await liveCourse(2);
    const [s0, s1] = lc.students;
    if (!s0 || !s1) throw new Error('need 2 students');
    const id = uuidv7();
    const t = clock();
    await d1
      .prepare(
        `INSERT INTO activities (id, course_id, kind, title, status, status_changed_at, flushed_at, response_count, submission_count, created_by, created_at, updated_at)
       VALUES (?, ?, 'peer', 'Peer', 'closed', ?, ?, 3, 2, ?, ?, ?)`,
      )
      .bind(id, lc.cid, t, t, lc.teacher.id, t, t)
      .run();
    const review = (reviewer: string, criterion: string) =>
      d1
        .prepare(
          `INSERT INTO peer_reviews (id, activity_id, reviewer_id, target_user_id, criterion_id, score, submitted_at) VALUES (?, ?, ?, ?, ?, 5, ?)`,
        )
        .bind(uuidv7(), id, reviewer, reviewer === s0.id ? s1.id : s0.id, criterion, t);
    await d1.batch([review(s0.id, 'c1'), review(s0.id, 'c2'), review(s1.id, 'c1')]);
    // No responses / submissions rows exist for a peer activity; counting those would flag it every night.
    expect((await consistencyCheck(env)).mismatches).not.toContain(id);

    // Drop s1's only review: 2 rows from 1 reviewer, against sealed 3 / 2.
    await d1.prepare(`DELETE FROM peer_reviews WHERE activity_id = ? AND reviewer_id = ?`).bind(id, s1.id).run();
    expect((await consistencyCheck(env)).mismatches).toContain(id);
  });

  it('reports activities still open past hard_close_at or stuck settling', async () => {
    const lc = await liveCourse(0);
    const fresh = clock();
    const old = fresh - 24 * 3_600_000;
    const ins = (id: string, status: string, hardCloseAt: number, changedAt: number) =>
      d1
        .prepare(
          `INSERT INTO activities (id, course_id, kind, title, status, opened_at, hard_close_at, status_changed_at, created_by, created_at, updated_at)
         VALUES (?, ?, 'question', 'Q', ?, ?, ?, ?, ?, ?, ?)`,
        )
        .bind(id, lc.cid, status, old, hardCloseAt, changedAt, lc.teacher.id, old, old);
    const [pastCap, stuck, live] = [uuidv7(), uuidv7(), uuidv7()];
    await d1.batch([
      ins(pastCap, 'open', old + 3_600_000, old),
      ins(stuck, 'flushing', fresh + 3_600_000, old),
      ins(live, 'open', fresh + 3_600_000, old),
    ]);
    const r = await consistencyCheck(env);
    expect(r.overdue).toEqual(expect.arrayContaining([pastCap, stuck]));
    expect(r.overdue).not.toContain(live);
  });
});

describe('consistency check: limits', () => {
  it('reports truncated when a query hits CRON_BATCH_LIMIT, and not otherwise', async () => {
    const lc = await liveCourse(0);
    expect((await consistencyCheck(env)).truncated).toBe(false);
    const at = clock();
    // Closed sheets settled just now with record_count 0 and no records: consistent, but more of them than one run reads.
    const insert = () =>
      d1
        .prepare(
          `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, opened_at, closes_at, status_changed_at, flushed_at, record_count, created_by, created_at)
         VALUES (?, ?, 'Done', 'quick', 'closed', 3, 5, ?, ?, ?, ?, 0, ?, ?)`,
        )
        .bind(uuidv7(), lc.cid, at, at, at, at, lc.teacher.id, at);
    await d1.batch(Array.from({ length: POLICY.CRON_BATCH_LIMIT + 1 }, insert));
    const r = await consistencyCheck(env);
    expect(r.truncated).toBe(true);
    expect(r.checked).toBeGreaterThanOrEqual(POLICY.CRON_BATCH_LIMIT);
  });
});
