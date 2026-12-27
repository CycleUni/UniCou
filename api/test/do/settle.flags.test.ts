/**
 * Publishing and taking back while a run settles (SDD §22.32, T-LIVE-07): the settle writes the flags it was built with, and the
 * Worker copies a change to the database after the live object took it. Whatever the order, what the teacher did last stays.
 */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import postgres from 'postgres';
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import {
  connect,
  createQuestion,
  drainAlarms,
  hello,
  liveCourse,
  playQuestion,
  unitPhase,
  type LiveCourse,
  type Question,
} from '../helpers/live';
import { d1 } from '../pg';

const pause = (ms: number) => scheduler.wait(ms);
const until = async (what: string, ready: () => boolean | Promise<boolean>) => {
  for (let i = 0; i < 200; i++) {
    if (await ready()) return;
    await pause(25);
  }
  throw new Error(`never ${what}`);
};

const patch = (lc: LiveCourse, q: Question, body: Record<string, unknown>) =>
  call('PATCH', `/activities/${q.id}/live`, { body, headers: lc.staffHeaders });
const close = async (lc: LiveCourse, q: Question) => {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
};
const row = (q: Question) =>
  d1
    .prepare(
      `SELECT status, run_no, revealed, show_names, CASE WHEN first_revealed_at IS NULL THEN 0 ELSE 1 END AS ever FROM activities WHERE id = ?`,
    )
    .bind(q.id)
    .first<{ status: string; run_no: number; revealed: number; show_names: number; ever: number }>();

async function liveExam(): Promise<{ lc: LiveCourse; q: Question }> {
  const lc = await liveCourse(1);
  const q = await createQuestion(lc, { kind: 'exam' }, { points: 1 });
  await playQuestion(lc, q);
  return { lc, q };
}

/** The settle's next batch, built but not sent until `send()`; `fail` then loses it. */
async function holdSettle(lc: LiveCourse) {
  const held = { reached: false, sent: false, fail: false };
  type Batch = (...args: unknown[]) => Promise<unknown>;
  await runInDurableObject(lc.stub, (i) => {
    const o = i as unknown as { batch: Batch };
    const send = o.batch.bind(i);
    o.batch = async (...args) => {
      if (held.reached) return send(...args);
      held.reached = true;
      while (!held.sent) await pause(10);
      if (held.fail) throw new Error('injected: the settle was not written');
      return send(...args);
    };
  });
  return {
    built: () => until('settled', () => held.reached),
    send: () => {
      held.sent = true;
    },
    lose: () => {
      held.fail = true;
      held.sent = true;
    },
  };
}

/** Sends `body` while the settle is on its way, gives it every chance to be written first, then lets the settle go. */
async function duringSettle(lc: LiveCourse, q: Question, body: Record<string, unknown>, end: 'send' | 'lose' = 'send') {
  const settle = await holdSettle(lc);
  const settled = drainAlarms(lc.stub);
  await settle.built();
  const patched = patch(lc, q, body);
  await Promise.race([patched, pause(500)]);
  settle[end]();
  const res = await patched;
  await settled;
  return res;
}

describe('a change made while the settle is being written', () => {
  it('results taken back stay taken back, for the student too', async () => {
    const { lc, q } = await liveExam();
    const s = lc.students[0] ?? lc.teacher;
    expect(
      (
        await call('POST', `/activities/${q.id}/submission`, {
          body: { answers: [{ item_id: q.items[0]?.id, answer: { options: [q.items[0]?.options[1]?.id] } }] },
          headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
        })
      ).status,
    ).toBe(200);
    await close(lc, q);
    expect((await patch(lc, q, { revealed: true })).status).toBe(200);
    const res = await duringSettle(lc, q, { revealed: false });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ revealed: false });
    // The first publishing is still known: it rules out a make-up.
    expect(await row(q)).toMatchObject({ status: 'closed', revealed: 0, ever: 1 });
    const seen = await call('GET', `/activities/${q.id}`, { headers: await bearer(s) });
    expect(await seen.json()).toMatchObject({ revealed: false });
  });

  it('results published stay published', async () => {
    const { lc, q } = await liveExam();
    await close(lc, q);
    const res = await duringSettle(lc, q, { revealed: true });
    expect(res.status).toBe(200);
    expect(await row(q)).toMatchObject({ status: 'closed', revealed: 1, ever: 1 });
    expect(await res.json()).toMatchObject({ revealed: true, phase: 'closed' });
  });

  it('is written by the next attempt when this one is lost', async () => {
    const { lc, q } = await liveExam();
    await close(lc, q);
    expect((await patch(lc, q, { revealed: true })).status).toBe(200);
    expect((await duringSettle(lc, q, { revealed: false }, 'lose')).status).toBe(200);
    expect(await unitPhase(lc.stub, q.id)).toBe('closed');
    expect(await row(q)).toMatchObject({ status: 'closed', revealed: 0 });
  });

  it('a key shown on a question reaches the class right after the settled event', async () => {
    const lc = await liveCourse(1);
    const s = lc.students[0] ?? lc.teacher;
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    const { socket } = await connect(lc, s);
    await hello(socket);
    if (socket === null) throw new Error('no socket');
    await close(lc, q);
    expect((await duringSettle(lc, q, { revealed: true })).status).toBe(200);
    expect((await socket.next('activity.settled')).data).toMatchObject({ activity_id: q.id, revealed: false });
    // The screens read the question again, now with its key.
    expect((await socket.next('course.changed')).data).toMatchObject({ scope: 'activities', id: q.id });
    const order = socket.messages.map((m) => m.type).filter((t) => t === 'activity.settled' || t === 'course.changed');
    expect(order.at(-1)).toBe('course.changed');
    const seen = await (await call('GET', `/activities/${q.id}`, { headers: await bearer(s) })).json<Question>();
    expect(seen).toMatchObject({ revealed: true });
    expect(seen.items[0]?.options.map((o) => o.is_correct)).toEqual([false, true, false, false]);
  });

  it('names shown on a question stay shown', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await close(lc, q);
    const names = (await row(q))?.show_names === 1;
    expect((await duringSettle(lc, q, { show_names: !names })).status).toBe(200);
    expect(await row(q)).toMatchObject({ status: 'closed', show_names: names ? 0 : 1 });
  });
});

describe('a change that reaches the database late', () => {
  const settledAs = `status = 'closed', closed_at = 1, flushed_at = 1`;
  /** Sends `body`; before its copy is written, `meanwhile` is (the copy waits for that row). */
  async function overtaken(lc: LiveCourse, q: Question, body: Record<string, unknown>, meanwhile: string): Promise<Response> {
    const other = postgres(env.UNICOU_DB.connectionString, { max: 1, fetch_types: false });
    try {
      await other.unsafe('BEGIN');
      await other.unsafe(`UPDATE activities SET ${meanwhile} WHERE id = $1`, [q.id]);
      const patched = patch(lc, q, body);
      await until('waited for the row', async () => {
        const w = await d1
          .prepare(`SELECT COUNT(*) AS n FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'`)
          .first<{ n: number }>();
        return (w?.n ?? 0) >= 1;
      });
      await other.unsafe('COMMIT');
      return await patched;
    } finally {
      await other.end();
    }
  }

  it('publishing does not undo a take-back made after the exam settled', async () => {
    const { lc, q } = await liveExam();
    expect((await overtaken(lc, q, { revealed: true }, `${settledAs}, revealed = 0`)).status).toBe(200);
    expect(await row(q)).toMatchObject({ status: 'closed', revealed: 0, ever: 1 });
  });

  it('taking back still counts after the exam settled published', async () => {
    const { lc, q } = await liveExam();
    expect((await overtaken(lc, q, { revealed: false }, `${settledAs}, revealed = 1`)).status).toBe(200);
    expect(await row(q)).toMatchObject({ status: 'closed', revealed: 0 });
  });

  it('another setting does not bring published results back', async () => {
    const { lc, q } = await liveExam();
    expect((await patch(lc, q, { revealed: true })).status).toBe(200);
    expect((await overtaken(lc, q, { show_names: true }, `revealed = 0`)).status).toBe(200);
    expect(await row(q)).toMatchObject({ revealed: 0, show_names: 1 });
  });

  it('nothing of it reaches the next run', async () => {
    const { lc, q } = await liveExam();
    await overtaken(lc, q, { revealed: true }, `status = 'ready', revealed = 0, run_no = run_no + 1`);
    expect(await row(q)).toMatchObject({ status: 'ready', run_no: 2, revealed: 0, ever: 0 });
  });
});
