import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { consistencyCheck } from '../../src/jobs/consistency';
import { uuidv7 } from '../../src/lib/ids';
import { checkIn, closeAndSettle, liveCourse, openSheet } from '../helpers/live';

describe('daily consistency check', () => {
  it('passes for correctly settled sheets and reports record_count drift and units stuck past their cap', async () => {
    const lc = await liveCourse(2);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await closeAndSettle(lc, s.id);
    let r = await consistencyCheck(env);
    expect(r.mismatches).not.toContain(s.id);

    await env.DB.prepare(`UPDATE attendance_records SET rev = 2 WHERE attendance_id = ? AND user_id = ?`)
      .bind(s.id, lc.students[1]?.id ?? '')
      .run();
    const stuck = uuidv7();
    const old = Date.now() - 24 * 3_600_000;
    await env.DB.prepare(
      `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, opened_at, closes_at, status_changed_at, created_by, created_at)
       VALUES (?, ?, 'Stuck', 'quick', 'closing', 3, 5, ?, ?, ?, ?, ?)`,
    )
      .bind(stuck, (await liveCourse(0)).cid, old, old, old, lc.teacher.id, old)
      .run();
    r = await consistencyCheck(env);
    expect(r.mismatches).toContain(s.id);
    expect(r.overdue).toContain(stuck);
  });
});
