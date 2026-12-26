/** SDD §10.3.7 / §17.1: evict the DO after every step; the unit must still converge to `closed`. */
import { d1 } from '../pg';
import { env } from 'cloudflare:workers';
import { runDurableObjectAlarm, runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { rawLiveStub } from '../../src/services/live/liveClient';
import { call } from '../helpers/app';
import {
  advance,
  answer,
  bulkStudents,
  checkIn,
  clock,
  createQuestion,
  d1Sheet,
  drainAlarms,
  evictDurableObject,
  liveCourse,
  openSheet,
  opt,
  playQuestion,
} from '../helpers/live';

async function evict(cid: string) {
  try {
    await evictDurableObject(rawLiveStub(env, cid));
  } catch {
    // not running right now — equivalent to having been evicted
  }
}

describe('restart injection', () => {
  it('evicting after every alarm step still converges (records survive in DO storage)', async () => {
    const lc = await liveCourse(3);
    const s = await openSheet(lc);
    for (const st of lc.students) await checkIn(lc, st, s.id);
    await evict(lc.cid);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    for (let i = 0; i < 30; i++) {
      await evict(lc.cid);
      const stub = rawLiveStub(env, lc.cid);
      const at = await runInDurableObject(stub, (_i, state) => state.storage.getAlarm());
      if (at === null) break;
      if (at > clock()) advance(at - clock());
      await runDurableObjectAlarm(stub);
    }
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 3 });
  });

  it('a restart between a successful verify and recording it locally is treated as success', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub); // seal, records, verify → closed
    expect((await d1Sheet(s.id))?.status).toBe('closed');
    // Rewind the DO's local phase to "verify pending" as if it died before recording the result.
    await runInDurableObject(lc.stub, (_i, state) => {
      state.storage.sql.exec(
        `UPDATE live_units SET phase = 'flushing', flush_step = 'verify', next_retry_at = 0, purge_after = NULL WHERE unit_id = ?`,
        s.id,
      );
    });
    await evict(lc.cid);
    await runDurableObjectAlarm(rawLiveStub(env, lc.cid));
    const phase = await runInDurableObject(
      rawLiveStub(env, lc.cid),
      (_i, state) => state.storage.sql.exec<{ p: string }>(`SELECT phase AS p FROM live_units WHERE unit_id = ?`, s.id).one().p,
    );
    expect(phase).toBe('closed');
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 1 });
  });

  it('300 check-ins + restarts mid-flush: D1 ends with exactly 300', async () => {
    const lc = await liveCourse(0);
    const students = await bulkStudents(lc.cid, 300);
    const s = await openSheet(lc);
    await runInDurableObject(lc.stub, (_i, state) => {
      let n = 0;
      for (const u of students) {
        n++;
        state.storage.sql.exec(
          `INSERT INTO live_checkins (attendance_id, user_id, lseq, status, source, gps_flag, updated_at, rev) VALUES (?, ?, ?, 'on_time', 'self', 'none', 1, 1)`,
          s.id,
          u.id,
          n,
        );
      }
      state.storage.sql.exec(`INSERT INTO meta (k, v) VALUES ('lseq', ?) ON CONFLICT (k) DO UPDATE SET v = excluded.v`, String(n));
    });
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    for (let i = 0; i < 30; i++) {
      await evict(lc.cid);
      const stub = rawLiveStub(env, lc.cid);
      const at = await runInDurableObject(stub, (_i, state) => state.storage.getAlarm());
      if (at === null || at > clock() + 3_600_000) break;
      if (at > clock()) advance(at - clock());
      await runDurableObjectAlarm(stub);
    }
    expect(await d1Sheet(s.id)).toMatchObject({ status: 'closed', record_count: 300 });
  });

  it('an answer sent again after a restart, or after the class closed, is the one already taken', async () => {
    const lc = await liveCourse(1);
    const [st = lc.teacher] = lc.students;
    // With revising on, taking it twice would show: the second would be a new version.
    const q = await createQuestion(lc, { allow_revise: true });
    await playQuestion(lc, q);
    const key = crypto.randomUUID();
    const send = () => answer(st, q, { options: [opt(q, 'B')] }, key);
    const first = await (await send()).json<{ response_id: string; rev: number }>();
    expect(first.rev).toBe(1);
    await evict(lc.cid);
    const again = await send();
    expect(again.headers.get('Idempotent-Replayed')).toBe('true');
    expect(await again.json()).toEqual(first);
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    const late = await send();
    expect([late.status, await late.json()]).toEqual([200, first]);
    const { results } = await d1.prepare(`SELECT id, rev FROM responses WHERE activity_id = ?`).bind(q.id).all();
    expect(results).toEqual([{ id: first.response_id, rev: 1 }]);
  });
});
