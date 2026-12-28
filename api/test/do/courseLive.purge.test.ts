/**
 * The object's copy of a finished class goes a day after it settled: activities together, in one alarm and by dropping the
 * tables (a DELETE costs a row written for every row), an attendance sheet at exactly its own time, whatever else is held.
 */
import { evictDurableObject, runDurableObjectAlarm, runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import {
  advance,
  answer,
  checkIn,
  clock,
  closeAndSettle,
  createQuestion,
  drainAlarms,
  liveCourse,
  openSheet,
  opt,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;

const alarmAt = (lc: LiveCourse) => runInDurableObject(lc.stub, (_i, state) => state.storage.getAlarm());

/** The held units with the time each one's own copy is a day old, and the rows left in the tables a class fills. */
const held = (lc: LiveCourse) =>
  runInDurableObject(lc.stub, (_i, { storage: { sql } }) => {
    const count = (table: string) => sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM ${table}`).one().n;
    return {
      units: Object.fromEntries(
        sql
          .exec<{ id: string; at: number | null }>(`SELECT unit_id AS id, purge_after AS at FROM live_units`)
          .toArray()
          .map((u) => [u.id, u.at]),
      ),
      checkins: count('live_checkins'),
      answers: count('live_answers'),
      submissions: count('live_submissions'),
      idem: count('idem'),
    };
  });

/** One question every student answers and changes once (the second request has a row in `idem`), closed and settled. */
async function settledQuestion(lc: LiveCourse): Promise<Question> {
  lc.staffHeaders = await bearer(lc.teacher); // the clock may be past the last token's time
  const q = await createQuestion(lc, { allow_revise: true });
  await playQuestion(lc, q);
  for (const label of ['A', 'B']) for (const s of lc.students) expect((await answer(s, q, { options: [opt(q, label)] })).status).toBe(200);
  await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
  await drainAlarms(lc.stub, { until: clock() + 20_000 });
  return q;
}

/** Moves the clock to `at` and runs the alarm that is due there; the object must have asked for exactly that time. */
async function alarmDueAt(lc: LiveCourse, at: number): Promise<void> {
  expect(await alarmAt(lc)).toBe(at);
  advance(at - clock());
  await runDurableObjectAlarm(lc.stub);
}

describe('purge of a finished class', () => {
  it('drops the activities together at the last one, and a sheet with positions at its own time', async () => {
    const lc = await liveCourse(4);
    const sheet = await openSheet(lc, { mode: 'gps', center: { lat: 25, lng: 121.5, accuracy_m: 5 } });
    for (const s of lc.students) expect((await checkIn(lc, s, sheet.id, { lat: 25, lng: 121.5, accuracy_m: 5 })).status).toBe(200);
    await closeAndSettle(lc, sheet.id);
    advance(20 * MINUTE);
    const first = await settledQuestion(lc);
    advance(20 * MINUTE);
    const last = await settledQuestion(lc);

    const { units } = await held(lc);
    const [sheetAt, firstAt, lastAt] = [units[sheet.id] ?? 0, units[first.id] ?? 0, units[last.id] ?? 0];
    expect(sheetAt).toBeLessThan(firstAt);
    expect(firstAt).toBeLessThan(lastAt);

    const columns = () =>
      runInDurableObject(lc.stub, (_i, state) =>
        ['live_answers', 'live_submissions', 'idem'].map((t) => state.storage.sql.exec(`PRAGMA table_info(${t})`).toArray()),
      );
    const before = await columns();

    await drainAlarms(lc.stub, { until: sheetAt - 1 });
    expect((await held(lc)).checkins).toBe(4);
    await alarmDueAt(lc, sheetAt);
    expect(await held(lc)).toEqual({ units: { [first.id]: firstAt, [last.id]: lastAt }, checkins: 0, answers: 8, submissions: 8, idem: 8 });

    // No alarm for the first activity: the next one is the last activity's, and it leaves nothing to wake for.
    await alarmDueAt(lc, lastAt);
    expect(await held(lc)).toEqual({ units: {}, checkins: 0, answers: 0, submissions: 0, idem: 0 });
    expect(await alarmAt(lc)).toBeNull();
    expect(await columns()).toEqual(before);

    await settledQuestion(lc);
    expect((await held(lc)).answers).toBe(4);
  });

  it('waits no longer than LIVE_PURGE_WAIT_MAX for a unit that stays open, and leaves that unit alone', async () => {
    const lc = await liveCourse(3);
    const old = await settledQuestion(lc);
    const oldAt = (await held(lc)).units[old.id] ?? 0;
    await drainAlarms(lc.stub, { until: oldAt - HOUR });
    advance(oldAt - HOUR - clock());
    lc.staffHeaders = await bearer(lc.teacher);
    const open = await createQuestion(lc);
    await playQuestion(lc, open);
    for (const s of lc.students) expect((await answer(s, open, { options: [opt(open, 'A')] })).status).toBe(200);
    await drainAlarms(lc.stub, { until: oldAt + HOUR });
    expect((await held(lc)).answers).toBe(6);

    await alarmDueAt(lc, oldAt + POLICY.LIVE_PURGE_WAIT_MAX);
    expect(await held(lc)).toMatchObject({ units: { [open.id]: null }, answers: 3, submissions: 3, idem: 0 });
    expect(await alarmAt(lc)).toBeGreaterThan(clock());
  });

  it('keeps an activity opened again during the wait, and survives a restart in the middle of it', async () => {
    const lc = await liveCourse(3);
    const [s = lc.teacher] = lc.students;
    const again = await settledQuestion(lc);
    advance(HOUR);
    const other = await settledQuestion(lc);
    const { units } = await held(lc);
    const [againAt, otherAt] = [units[again.id] ?? 0, units[other.id] ?? 0];

    // Past its own time, waiting for the other one: opened again, it starts from Postgres and is no longer due.
    await drainAlarms(lc.stub, { until: otherAt - 1 });
    advance(againAt + MINUTE - clock());
    await evictDurableObject(lc.stub);
    await lc.stub.settle({ courseId: lc.cid });
    expect(await held(lc)).toMatchObject({ units: { [again.id]: againAt, [other.id]: otherAt }, answers: 6 });
    expect(await alarmAt(lc)).toBe(otherAt);
    lc.staffHeaders = await bearer(lc.teacher);
    await playQuestion(lc, again);
    expect(await (await answer(s, again, { options: [opt(again, 'C')] })).json()).toMatchObject({ rev: 3 });

    await drainAlarms(lc.stub, { until: otherAt });
    expect(await held(lc)).toMatchObject({ units: { [again.id]: null, [other.id]: otherAt }, answers: 6 });

    // Closed while the other one still waits: both have a time again, further apart than the wait, so the other goes alone.
    lc.staffHeaders = await bearer(lc.teacher);
    expect((await call('POST', `/activities/${again.id}/close`, { headers: lc.staffHeaders })).status).toBeLessThan(300);
    await drainAlarms(lc.stub, { until: clock() + 20_000 });
    await evictDurableObject(lc.stub);
    await alarmDueAt(lc, otherAt + POLICY.LIVE_PURGE_WAIT_MAX);
    const left = await held(lc);
    expect(Object.keys(left.units)).toEqual([again.id]);
    expect(left.answers).toBe(3);
    await alarmDueAt(lc, left.units[again.id] ?? 0);
    expect(await held(lc)).toMatchObject({ units: {}, answers: 0, submissions: 0, idem: 0 });
  });
});
