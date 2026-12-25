/**
 * What one class costs in Durable Object rows, the first free allowance the product runs out of (100,000 written and
 * 5,000,000 read a day): 60 students, a check-in, ten questions answered about two a second, and the purge a day later,
 * on a course whose event rings are already full. Lower a pin when it gets cheaper; never raise one.
 */
import { runDurableObjectAlarm, runInDurableObject } from 'cloudflare:test';
import { expect, it } from 'vitest';
import type { Store } from '../../src/durable-objects/live/store';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import {
  advance,
  answer,
  checkIn,
  clock,
  connect,
  createQuestion,
  liveCourse,
  openSheet,
  opt,
  playQuestion,
  type LiveCourse,
} from '../helpers/live';

const STUDENTS = 60;
const QUESTIONS = 10;

type Exec = SqlStorage['exec'];

/** Counts the rows of every statement and alarm of all objects until `restore`. */
async function countRows(lc: LiveCourse) {
  const cursors: SqlStorageCursor<Record<string, SqlStorageValue>>[] = [];
  let alarms = 0;
  let restore: () => void = () => undefined;
  await runInDurableObject(lc.stub, (_i, state) => {
    const sql = Object.getPrototypeOf(state.storage.sql) as { exec: Exec };
    const storage = Object.getPrototypeOf(state.storage) as { setAlarm: DurableObjectStorage['setAlarm'] };
    const { exec } = sql;
    const { setAlarm } = storage;
    sql.exec = function (this: SqlStorage, ...a: Parameters<Exec>) {
      const c = exec.apply(this, a);
      cursors.push(c);
      return c;
    } as Exec;
    storage.setAlarm = function (this: DurableObjectStorage, ...a: Parameters<typeof setAlarm>) {
      alarms++; // one row each (Cloudflare docs)
      return setAlarm.apply(this, a);
    };
    restore = () => {
      sql.exec = exec;
      storage.setAlarm = setAlarm;
    };
  });
  return {
    restore: () =>
      runInDurableObject(lc.stub, () => {
        restore();
      }),
    total: () => ({
      written: alarms + cursors.reduce((n, c) => n + c.rowsWritten, 0),
      read: cursors.reduce((n, c) => n + c.rowsRead, 0),
    }),
  };
}

/** The stats pushes waiting for their timer, which here goes by the test's clock: the class takes 30 s a question, the test far less. */
const timers: { at: number; run: () => void }[] = [];

function holdStatsTimers(): () => void {
  const real = globalThis.setTimeout;
  globalThis.setTimeout = ((run: () => void, ms?: number) =>
    ms === POLICY.LIVE_STATS_THROTTLE_MS ? timers.push({ at: clock() + ms, run }) : real(run, ms)) as typeof setTimeout;
  return () => {
    globalThis.setTimeout = real;
  };
}

/** Runs the timers and the alarms due until `until`, moving the clock to each alarm. Returns how many alarms ran. */
async function pump(lc: LiveCourse, until = clock()): Promise<number> {
  await runInDurableObject(lc.stub, () => {
    while ((timers[0]?.at ?? Number.POSITIVE_INFINITY) <= until) timers.shift()?.run();
  });
  for (let n = 0; ; n++) {
    const at = await runInDurableObject(lc.stub, (_i, s) => s.storage.getAlarm());
    if (at === null || at > until) return n;
    if (at > clock()) advance(at - clock());
    await runDurableObjectAlarm(lc.stub);
  }
}

it('a class of 60 stays within its rows', { timeout: 300_000 }, async () => {
  const lc = await liveCourse(STUDENTS);
  await runInDurableObject(lc.stub, (i) => {
    const { store } = i as unknown as { store: Store };
    const fill = (n: number, audience: string) => {
      for (let k = 0; k < n; k++)
        store.appendEvent(store.next('seq'), 'x', audience, {}, 1, POLICY.LIVE_EVENT_BUFFER, POLICY.LIVE_USER_EVENT_BUFFER);
    };
    fill(POLICY.LIVE_USER_EVENT_BUFFER + 100, 'user:u');
    fill(POLICY.LIVE_EVENT_BUFFER, 'all');
  });
  // Arrivals at random moments, 500 ms apart on average, the same ones every run.
  let seed = 7;
  const gap = () => {
    seed = (seed * 48_271) % 2_147_483_647;
    return Math.round(-Math.log(1 - seed / 2_147_483_647) * 500);
  };
  const rows = await countRows(lc);
  const release = holdStatsTimers();
  try {
    const sockets = [];
    for (const u of [lc.teacher, ...lc.students]) {
      const { socket } = await connect(lc, u);
      socket?.send('hello', {});
      await socket?.next('snapshot', 5000);
      sockets.push(socket);
    }
    const sheet = await openSheet(lc);
    for (const s of lc.students) {
      advance(gap());
      expect((await checkIn(lc, s, sheet.id)).status).toBe(200);
    }
    await call('POST', `/attendance/${sheet.id}/close`, { headers: lc.staffHeaders });
    await pump(lc, clock() + 20_000);
    for (let q = 0; q < QUESTIONS; q++) {
      const a = await createQuestion(lc);
      await playQuestion(lc, a);
      for (const s of lc.students) {
        advance(gap());
        await pump(lc);
        expect((await answer(s, a, { options: [opt(a, 'B')] })).status).toBe(200);
      }
      await pump(lc, clock() + 1000);
      await call('POST', `/activities/${a.id}/close`, { headers: lc.staffHeaders });
      await pump(lc, clock() + 20_000);
    }
    for (const s of sockets) s?.ws.close(1000, 'bye');
    await new Promise((r) => setTimeout(r, 300));
    const purgeAlarms = await pump(lc, clock() + POLICY.LIVE_PURGE_AFTER + 3_600_000);
    const { written, read } = rows.total();
    const left = await runInDurableObject(lc.stub, (_i, s) => s.storage.sql.exec(`SELECT 1 FROM live_units`).toArray().length);
    expect(left).toBe(0);
    console.log(`class of ${STUDENTS}: ${written} written, ${read} read, ${purgeAlarms} purge alarms`);
    expect(written).toBeLessThanOrEqual(2_500);
    expect(read).toBeLessThanOrEqual(27_000);
  } finally {
    release();
    await rows.restore();
  }
});
