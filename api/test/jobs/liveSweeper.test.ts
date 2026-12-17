import { d1 } from '../pg';
/** SDD §10.3.6: the sweeper only asks DOs to re-evaluate; it never writes unit status itself. */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { liveSweeper } from '../../src/jobs/liveSweeper';
import { POLICY } from '../../src/lib/policy';
import { uuidv7 } from '../../src/lib/ids';
import {
  advance,
  answer,
  checkIn,
  clock,
  createQuestion,
  d1Activity,
  d1Sheet,
  drainAlarms,
  liveCourse,
  openSheet,
  opt,
  playQuestion,
  unitPhase,
} from '../helpers/live';

describe('live sweeper', () => {
  it('kicks a unit whose DO alarm was lost (open past closes_at) through settle()', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc, { on_time_min: 1, late_min: 0 });
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await runInDurableObject(lc.stub, (_i, state) => state.storage.deleteAlarm());
    advance(60_000 + POLICY.LIVE_SUBMIT_GRACE_MS + POLICY.LIVE_SWEEP_STUCK_AFTER + 1);
    const report = await liveSweeper(env);
    expect(report.settled).toBeGreaterThanOrEqual(1);
    await drainAlarms(lc.stub); // settle() re-armed the alarm
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 1 });
  });

  it('adopts an orphan (D1 open, DO has no copy) so D1 converges', async () => {
    const lc = await liveCourse(1);
    const id = uuidv7();
    const t = Date.now();
    await d1
      .prepare(
        `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, opened_at, closes_at, status_changed_at, created_by, created_at)
       VALUES (?, ?, 'Orphan', 'quick', 'open', 1, 0, ?, ?, ?, ?, ?)`,
      )
      .bind(id, lc.cid, t - 600_000, t - 540_000, t - 600_000, lc.teacher.id, t - 600_000)
      .run();
    await liveSweeper(env);
    await drainAlarms(lc.stub);
    expect(await d1Sheet(id)).toMatchObject({ status: 'closed', record_count: 0 });
  });

  it('an activity still in use: copies the DO idle deadline to D1 instead of closing it', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    // 11 h in, an answer moves the DO's idle deadline; D1 still has the first one.
    advance(POLICY.LIVE_IDLE_CLOSE - 60 * 60_000);
    await answer(lc.students[0] ?? lc.teacher, q, { options: [opt(q, 'A')] });
    advance(2 * 60 * 60_000);
    await liveSweeper(env);
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    const row = await d1Activity(q.id);
    expect(row?.status).toBe('open');
    expect(row?.hard_close_at).toBeGreaterThan(clock());
  });

  it('leaves healthy units alone', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await liveSweeper(env);
    expect((await d1Sheet(s.id))?.status).toBe('open');
  });
});
