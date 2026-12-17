import { d1 } from '../pg';
/** The 30-second pulse (SDD §22.57; P1-19): one answer each, totals only after it ends, nothing ties them to a person. */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import {
  pulseAlerts,
  type PulseAnswer,
  type PulseCounts,
  type PulseMine,
  type PulseStats,
} from '../../src/durable-objects/live/units/pulse';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, clock, connect, drainAlarms, evictDurableObject, liveCourse, type LiveCourse, type TestSocket } from '../helpers/live';

const start = (lc: LiveCourse) => call('POST', `/courses/${lc.cid}/live-feedback/pulse`, { headers: lc.staffHeaders });
const end = (lc: LiveCourse) => call('POST', `/courses/${lc.cid}/live-feedback/pulse/end`, { headers: lc.staffHeaders });
const answer = async (lc: LiveCourse, user: { id: string }, a: Partial<PulseAnswer> = {}) =>
  call('PUT', `/courses/${lc.cid}/live-feedback/pulse/mine`, {
    body: { understanding: 'clear', pace: 'ok', volume: 'ok', ...a },
    headers: await bearer(user),
  });

async function snapshot(lc: LiveCourse, user: { id: string }) {
  const res = await call('GET', `/courses/${lc.cid}/live`, { headers: await bearer(user) });
  return (await res.json<{ pulse: PulseStats & PulseMine }>()).pulse;
}

async function socketFor(lc: LiveCourse, user: { id: string }): Promise<TestSocket> {
  const { socket } = await connect(lc, user);
  if (socket === null) throw new Error('no socket');
  socket.send('hello', {});
  await socket.next('snapshot');
  return socket;
}

function student(lc: LiveCourse, i = 0) {
  const s = lc.students[i];
  if (s === undefined) throw new Error('no student');
  return s;
}

const counts = (o: Partial<Record<keyof PulseCounts, Record<string, number>>>) => ({
  understanding: { clear: 0, partly: 0, lost: 0, ...o.understanding },
  pace: { slow: 0, ok: 0, fast: 0, ...o.pace },
  volume: { quiet: 0, ok: 0, loud: 0, ...o.volume },
});

/** Every value in every table of the object's SQLite. */
const dump = (lc: LiveCourse) =>
  runInDurableObject(lc.stub, (_i, state) =>
    JSON.stringify(
      state.storage.sql
        .exec<{ name: string }>(`SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE '\\_%' ESCAPE '\\'`)
        .toArray()
        .map(({ name }) => [name, state.storage.sql.exec(`SELECT * FROM "${name}"`).toArray()]),
    ),
  );

describe('pulse alert rules', () => {
  it('tells the teacher to explain again or change pace only from the thresholds up', () => {
    expect(pulseAlerts(counts({ understanding: { lost: 3, clear: 7 } }), 10)).toEqual(['reteach']);
    expect(pulseAlerts(counts({ understanding: { lost: 2, clear: 8 } }), 10)).toEqual([]);
    expect(pulseAlerts(counts({ pace: { fast: 4, ok: 6 } }), 10)).toEqual(['slow_down']);
    expect(pulseAlerts(counts({ pace: { slow: 4, ok: 6 } }), 10)).toEqual(['speed_up']);
    expect(pulseAlerts(counts({ pace: { fast: 3, ok: 7 } }), 10)).toEqual([]);
    expect(pulseAlerts(counts({ volume: { quiet: 3, ok: 7 } }), 10)).toEqual(['louder']);
    expect(pulseAlerts(counts({ volume: { loud: 3, ok: 7 } }), 10)).toEqual(['quieter']);
  });

  it('says nothing about fewer than the minimum', () => {
    expect(pulseAlerts(counts({ understanding: { lost: 4 } }), POLICY.PULSE_MIN_RESPONDERS - 1)).toEqual([]);
  });
});

describe('class pulse', () => {
  it('counts one answer each, shows only the number while running and the totals after it ends', async () => {
    const lc = await liveCourse(6);
    expect((await start(lc)).status).toBe(200);
    expect(await snapshot(lc, student(lc))).toEqual({
      round: 1,
      running: { ends_at: clock() + POLICY.PULSE_DURATION_MS, answered: false },
    });

    for (const [i, s] of lc.students.entries())
      expect((await answer(lc, s, { understanding: i < 3 ? 'lost' : 'clear', pace: 'fast' })).status).toBe(200);
    // A second answer changes nothing.
    const again = await (await answer(lc, student(lc), { understanding: 'clear' })).json<PulseMine>();
    expect(again.running).toMatchObject({ answered: true });

    const running = await snapshot(lc, lc.teacher);
    expect(running).toMatchObject({ running: { responders: 6 }, results: [] });
    expect(JSON.stringify(running)).not.toContain('lost');

    await drainAlarms(lc.stub, { until: clock() + POLICY.PULSE_DURATION_MS + POLICY.LIVE_SUBMIT_GRACE_MS });
    const done = await snapshot(lc, lc.teacher);
    expect(done.running).toBeNull();
    expect(done.results).toEqual([
      expect.objectContaining({
        round: 1,
        responders: 6,
        counts: counts({ understanding: { lost: 3, clear: 3 }, pace: { fast: 6 }, volume: { ok: 6 } }),
        alerts: ['reteach', 'slow_down'],
      }),
    ]);
    // Students never get totals.
    expect(await snapshot(lc, student(lc, 1))).toEqual({ round: 1, running: null });
  });

  it('keeps no breakdown at all when too few answered', async () => {
    const lc = await liveCourse(4);
    await start(lc);
    for (const s of lc.students) await answer(lc, s, { understanding: 'lost' });
    const done = await (await end(lc)).json<PulseStats>();
    expect(done.results).toEqual([expect.objectContaining({ responders: 4, counts: null, alerts: [] })]);
    expect(await dump(lc)).not.toContain('"lost"');
  });

  it('cannot be traced to a person: not in the object, not in D1, not in what is pushed', async () => {
    const lc = await liveCourse(5);
    const staff = await socketFor(lc, lc.teacher);
    const mine = await socketFor(lc, student(lc));
    await start(lc);
    for (const s of lc.students) await answer(lc, s, { understanding: 'lost', volume: 'quiet' });

    const rows = await runInDurableObject(lc.stub, (_i, state) => ({
      voters: state.storage.sql.exec(`SELECT * FROM live_pulse_voters`).toArray(),
      counts: state.storage.sql.exec(`SELECT * FROM live_pulse_counts`).toArray(),
    }));
    // While it runs: opaque tokens in one table, totals in another, nothing joining them.
    expect(rows.voters).toHaveLength(5);
    for (const v of rows.voters) expect(Object.keys(v)).toEqual(['token']);
    for (const c of rows.counts) expect(Object.keys(c).sort()).toEqual(['axis', 'choice', 'n']);
    for (const v of rows.voters) for (const s of lc.students) expect(v.token as string).not.toContain(s.id);
    // No table of the object has a row holding both a student's id and a choice.
    const tables = JSON.parse(await dump(lc)) as [string, Record<string, unknown>[]][];
    for (const [, all] of tables)
      for (const row of all) {
        const text = JSON.stringify(row);
        if (lc.students.some((s) => text.includes(s.id))) expect(text).not.toMatch(/"(lost|quiet)"/);
      }

    await end(lc);
    const left = await runInDurableObject(lc.stub, (_i, state) => ({
      voters: state.storage.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM live_pulse_voters`).one().n,
      pulse: state.storage.sql.exec(`SELECT salt FROM live_pulse`).toArray(),
      events: state.storage.sql.exec<{ type: string; audience: string; data_json: string }>(`SELECT * FROM events`).toArray(),
    }));
    expect(left.voters).toBe(0);
    expect(left.pulse).toEqual([{ salt: null }]);
    expect(JSON.stringify(left.events.filter((e) => e.type.startsWith('pulse.')))).not.toContain(student(lc).id);
    const pulseTables = await d1
      .prepare(`SELECT tablename AS name FROM pg_tables WHERE schemaname = 'public' AND tablename LIKE '%pulse%'`)
      .all();
    expect(pulseTables.results).toEqual([]);

    const result = await staff.next('pulse.result');
    expect(JSON.stringify(result.data)).not.toContain(student(lc).id);
    expect(mine.messages.some((m) => m.type === 'pulse.result' || m.type === 'pulse.update')).toBe(false);
    for (const s of [staff, mine]) s.ws.close();
  });

  it('reaches students at once, sends staff one throttled count, and ends by itself', async () => {
    const lc = await liveCourse(3);
    const staff = await socketFor(lc, lc.teacher);
    const phone = await socketFor(lc, student(lc));
    await start(lc);
    expect((await phone.next('pulse.state')).data).toEqual({ round: 1, ends_at: clock() + POLICY.PULSE_DURATION_MS });
    // A second tap by the teacher is the first one.
    advance(1_000);
    expect((await (await start(lc)).json<PulseStats>()).round).toBe(1);

    for (const s of lc.students) await answer(lc, s);
    await drainAlarms(lc.stub, { until: clock() + POLICY.PULSE_PUSH_THROTTLE_MS });
    expect((await staff.next('pulse.update')).data).toEqual({ round: 1, responders: 3 });
    expect(staff.messages.filter((m) => m.type === 'pulse.update')).toHaveLength(1);

    await drainAlarms(lc.stub, { until: clock() + POLICY.PULSE_DURATION_MS + POLICY.LIVE_SUBMIT_GRACE_MS });
    expect((await phone.next('pulse.state')).data).toEqual({ round: 1, ends_at: null });
    await staff.next('pulse.result');
    const late = await answer(lc, student(lc));
    expect(late.status).toBe(409);
    expect(await errCode(late)).toBe('feedback.errPulseOver');
    for (const s of [staff, phone]) s.ws.close();
  });

  it('keeps a trend across pulses, survives eviction, and goes with the class', async () => {
    const lc = await liveCourse(5);
    await start(lc);
    for (const s of lc.students) await answer(lc, s, { understanding: 'lost' });
    await end(lc);
    await start(lc);
    await answer(lc, student(lc));
    await evictDurableObject(lc.stub);
    expect(await snapshot(lc, student(lc))).toMatchObject({ round: 2, running: { answered: true } });
    for (const s of lc.students.slice(1)) await answer(lc, s);
    const two = await (await end(lc)).json<PulseStats>();
    expect(two.results.map((r) => [r.round, r.counts?.understanding.lost])).toEqual([
      [1, 5],
      [2, 0],
    ]);

    expect((await call('POST', `/courses/${lc.cid}/class-sessions/current/end`, { headers: lc.staffHeaders })).status).toBe(200);
    expect(await snapshot(lc, lc.teacher)).toEqual({ round: 2, running: null, results: [] });
  });

  it('needs all three axes, and only students answer', async () => {
    const lc = await liveCourse(1);
    await start(lc);
    const bad = await call('PUT', `/courses/${lc.cid}/live-feedback/pulse/mine`, {
      body: { understanding: 'lost' },
      headers: await bearer(student(lc)),
    });
    expect(bad.status).toBe(400);
    expect((await call('PUT', `/courses/${lc.cid}/live-feedback/pulse/mine`, { body: {}, headers: lc.staffHeaders })).status).toBe(403);
    expect((await call('POST', `/courses/${lc.cid}/live-feedback/pulse`, { headers: await bearer(student(lc)) })).status).toBe(403);
  });
});
