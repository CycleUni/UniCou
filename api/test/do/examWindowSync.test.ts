/**
 * Exam windows reach the live object from many requests at once (SDD §22.32.3): what it holds in the end is what the database
 * holds, whatever order the calls arrive in; two make-ups starting together keep both students; and what is read before a
 * database call never overwrites what changed during it.
 */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { withDb } from '../../src/db';
import type { CourseLive } from '../../src/durable-objects/live/CourseLive';
import type { ExamWindowRow } from '../../src/durable-objects/live/store';
import { loadActivity } from '../../src/services/activities/activities';
import { configOf } from '../../src/services/activities/live';
import { call } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  advance,
  clock,
  createQuestion,
  drainAlarms,
  liveCourse,
  playQuestion,
  unitPhase,
  type LiveCourse,
  type Question,
} from '../helpers/live';
import { d1 } from '../pg';

const MIN = 60_000;
type Json = Record<string, unknown>;

async function createExam(lc: LiveCourse): Promise<Question> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Final', duration_sec: 600, items: [{ type: 'text', prompt: 'Explain.', points: 3 }] },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(201);
  return res.json();
}

async function putWindow(lc: LiveCourse, q: Question, s: TestUser, body: Json) {
  const res = await call('PUT', `/activities/${q.id}/windows/${s.id}`, { body: { reason: 'other', ...body }, headers: lc.staffHeaders });
  expect(res.status).toBe(200);
}

const held = (lc: LiveCourse, q: Question) =>
  runInDurableObject(lc.stub, (_i, state) =>
    state.storage.sql
      .exec<{ user_id: string }>(`SELECT user_id FROM live_exam_windows WHERE activity_id = ? ORDER BY user_id`, q.id)
      .toArray()
      .map((r) => r.user_id),
  );

const windowRow = (q: Question, s: TestUser, over: Partial<ExamWindowRow>): ExamWindowRow => ({
  activity_id: q.id,
  run_no: 1,
  user_id: s.id,
  extra_sec: null,
  multiplier_pct: null,
  makeup_starts_at: null,
  makeup_ends_at: null,
  ...over,
});

const lastWindowEvent = (lc: LiveCourse, s: TestUser) =>
  runInDurableObject(lc.stub, (_i, state) => {
    const rows = state.storage.sql
      .exec<{ data_json: string }>(`SELECT data_json FROM events WHERE type = 'exam.window' AND audience = ? ORDER BY seq`, `user:${s.id}`)
      .toArray();
    return JSON.parse(rows.at(-1)?.data_json ?? 'null') as Json | null;
  });

describe('window edits that reach the live exam in the wrong order', () => {
  it('two edits keep both students’ windows', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await createExam(lc);
    const { ends_at: end } = await playQuestion(lc, q);
    await putWindow(lc, q, a, { extra_sec: 300 });
    await putWindow(lc, q, b, { extra_sec: 600 });
    // The first edit's call comes last, with the set as it was before the second edit.
    const late = { activity_id: q.id, run_no: 1, user_id: b.id, state: 'class' as const, my_ends_at: end };
    const res = await lc.stub.syncExamWindows({
      courseId: lc.cid,
      activityId: q.id,
      runNo: 1,
      windows: [windowRow(q, a, { extra_sec: 300 })],
      events: [late],
    });
    expect(res).toEqual({ ok: true, value: { live: true } });
    expect(await held(lc, q)).toEqual([a.id, b.id].sort());
    // What it tells the student is what holds now, not what the late call worked out.
    expect(await lastWindowEvent(lc, b)).toMatchObject({ my_ends_at: (end ?? 0) + 600_000 });
  });

  it('a window taken away stays away, and its student is told the class’s time', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await createExam(lc);
    const { ends_at: end } = await playQuestion(lc, q);
    await putWindow(lc, q, a, { extra_sec: 300 });
    await putWindow(lc, q, b, { extra_sec: 600 });
    expect((await call('DELETE', `/activities/${q.id}/windows/${a.id}`, { headers: lc.staffHeaders })).status).toBe(204);
    await lc.stub.syncExamWindows({
      courseId: lc.cid,
      activityId: q.id,
      runNo: 1,
      windows: [windowRow(q, a, { extra_sec: 300 }), windowRow(q, b, { extra_sec: 600 })],
      events: [{ activity_id: q.id, run_no: 1, user_id: a.id, state: 'extended', my_ends_at: (end ?? 0) + 300_000 }],
    });
    expect(await held(lc, q)).toEqual([b.id]);
    expect(await lastWindowEvent(lc, a)).toMatchObject({ state: 'class', my_ends_at: end });
  });

  it('takes the call’s own set when the database cannot be read', async () => {
    const lc = await liveCourse(1);
    const [a = lc.teacher] = lc.students;
    const q = await createExam(lc);
    await playQuestion(lc, q);
    await runInDurableObject(lc.stub, (i) => {
      (i as unknown as { readExamWindows: () => Promise<never> }).readExamWindows = () => Promise.reject(new Error('database away'));
    });
    const res = await lc.stub.syncExamWindows({
      courseId: lc.cid,
      activityId: q.id,
      runNo: 1,
      windows: [windowRow(q, a, { extra_sec: 300 })],
      events: [],
    });
    expect(res).toEqual({ ok: true, value: { live: true } });
    expect(await held(lc, q)).toEqual([a.id]);
  });
});

describe('make-ups that start together', () => {
  /** A settled exam whose make-up runs now for `users`, and the call the Worker makes for one of them. */
  async function makeups(lc: LiveCourse, users: TestUser[]) {
    const q = await createExam(lc);
    await playQuestion(lc, q);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    const starts = clock() + MIN;
    const ends = starts + 10 * MIN;
    for (const s of users) await putWindow(lc, q, s, { makeup_starts_at: starts, makeup_ends_at: ends });
    advance(MIN + 1000);
    const a = await loadActivity(env, q.id);
    const input = (s: TestUser): Parameters<CourseLive['openMakeup']>[0] => ({
      courseId: lc.cid,
      activityId: q.id,
      runNo: 1,
      config: configOf(a, {}, '', lc.students.length),
      userIds: [s.id],
      windows: [windowRow(q, s, { makeup_starts_at: starts, makeup_ends_at: ends })],
      generalEndedAt: a.row.general_ended_at ?? a.row.closed_at ?? 0,
      openedAt: a.row.opened_at ?? 0,
      endsAt: a.row.ends_at,
    });
    return { q, input };
  }
  const inMakeup = async (lc: LiveCourse, q: Question) => {
    const live = await runInDurableObject(lc.stub, (_i, state) => {
      const [u] = state.storage.sql.exec<{ config_json: string }>(`SELECT config_json FROM live_units WHERE unit_id = ?`, q.id).toArray();
      return (JSON.parse(u?.config_json ?? '{}') as { makeup?: { user_ids: string[] } }).makeup?.user_ids.sort();
    });
    const row = await d1.prepare(`SELECT makeup_base_json FROM activities WHERE id = ?`).bind(q.id).first<{ makeup_base_json: string }>();
    return { live, stored: (JSON.parse(row?.makeup_base_json ?? '{}') as { user_ids?: string[] }).user_ids?.sort() };
  };

  it('the second of two opening calls joins the first', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const { q, input } = await makeups(lc, [a, b]);
    const res = await runInDurableObject(lc.stub, (i) => Promise.all([i.openMakeup(input(a)), i.openMakeup(input(b))]));
    expect(res).toEqual([
      { ok: true, value: { opened: true, added: [a.id] } },
      { ok: true, value: { opened: false, added: [b.id] } },
    ]);
    const both = [a.id, b.id].sort();
    expect(await inMakeup(lc, q)).toEqual({ live: both, stored: both });
    expect(await held(lc, q)).toEqual(both);
  });

  it('two students added at once are both in it', async () => {
    const lc = await liveCourse(3);
    const [a = lc.teacher, b = lc.teacher, c = lc.teacher] = lc.students;
    const { q, input } = await makeups(lc, [a, b, c]);
    await lc.stub.openMakeup(input(a));
    const res = await runInDurableObject(lc.stub, (i) => Promise.all([i.openMakeup(input(b)), i.openMakeup(input(c))]));
    expect(res.map((r) => (r.ok ? r.value.added : r.code))).toEqual([[b.id], [c.id]]);
    const all = [a.id, b.id, c.id].sort();
    expect(await inMakeup(lc, q)).toEqual({ live: all, stored: all });
  });

  it('a student added twice keeps what they wrote in between', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const { q, input } = await makeups(lc, [a, b]);
    await lc.stub.openMakeup(input(a));
    const res = await runInDurableObject(lc.stub, async (i) => {
      const [first, second] = [i.openMakeup(input(b)), i.openMakeup(input(b))];
      return [await first, await second];
    });
    expect(res.map((r) => (r.ok ? r.value.added : r.code))).toEqual([[b.id], []]);
    const paper = await call('GET', `/activities/${q.id}`, { headers: await bearer(b) });
    expect(await paper.json()).toMatchObject({ status: 'open' });
  });
});

describe('what changes while the database is written', () => {
  type Inside = {
    syncGeneralEnd: (id: string) => Promise<void>;
    updateActivityLive: CourseLive['updateActivityLive'];
    alarm: () => Promise<void>;
  };
  /** One alarm turn, and `change` as soon as that turn waits for the database. */
  const duringTurn = (lc: LiveCourse, change: Partial<Parameters<CourseLive['updateActivityLive']>[0]> & { activityId: string }) =>
    runInDurableObject(lc.stub, async (i) => {
      const o = i as unknown as Inside;
      const turn = o.alarm();
      const changed = await o.updateActivityLive({ courseId: lc.cid, ...change });
      await turn;
      return changed.ok;
    });
  const config = (lc: LiveCourse, q: Question) =>
    runInDurableObject(lc.stub, (_i, state) => {
      const [u] = state.storage.sql.exec<{ config_json: string }>(`SELECT config_json FROM live_units WHERE unit_id = ?`, q.id).toArray();
      return JSON.parse(u?.config_json ?? '{}') as Json;
    });

  it('a setting changed while the class end is copied is kept', async () => {
    const lc = await liveCourse(1);
    const [a = lc.teacher] = lc.students;
    const q = await createExam(lc);
    await playQuestion(lc, q);
    await putWindow(lc, q, a, { extra_sec: 600 });
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    const before = await config(lc, q);
    expect(before).toMatchObject({ general_end_synced: true });
    await runInDurableObject(lc.stub, async (i, state) => {
      const o = i as unknown as Inside;
      const copying = withDb(state, () => o.syncGeneralEnd(q.id));
      const changed = o.updateActivityLive({ courseId: lc.cid, activityId: q.id, showNames: before.show_names !== true });
      await copying;
      await changed;
    });
    expect(await config(lc, q)).toMatchObject({ general_end_synced: true, show_names: before.show_names !== true });
  });

  it('a question given more time while another one is copied stays open', async () => {
    const lc = await liveCourse(1);
    const first = await createQuestion(lc);
    await playQuestion(lc, first);
    expect((await call('POST', `/activities/${first.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    const second = await createQuestion(lc);
    await playQuestion(lc, second, { duration_sec: 10 });
    advance(20_000);
    expect(await duringTurn(lc, { activityId: second.id, extendSec: 60 })).toBe(true);
    expect(await unitPhase(lc.stub, first.id)).toBe('closed');
    expect(await unitPhase(lc.stub, second.id)).toBe('open');
  });

  it('an exam given more time while its last papers are collected stays open', async () => {
    const lc = await liveCourse(1);
    const [a = lc.teacher] = lc.students;
    const end = clock() + 20 * MIN;
    const res = await call('POST', `/courses/${lc.cid}/activities`, {
      body: {
        kind: 'exam',
        title: 'Final',
        items: [{ type: 'text', prompt: 'Explain.', points: 3 }],
        exam: { timing: 'personal', latest_end_at: end, monitor: true },
      },
      headers: lc.staffHeaders,
    });
    expect(res.status).toBe(201);
    const q = await res.json<Question>();
    await playQuestion(lc, q);
    await call('GET', `/activities/${q.id}`, { headers: await bearer(a) });
    const draft = { seq: 1, answers: [{ item_id: q.items[0]?.id, answer: { text: 'so far' } }] };
    expect((await call('PUT', `/activities/${q.id}/draft`, { body: draft, headers: await bearer(a) })).status).toBe(200);
    advance(20 * MIN + 10_000);
    expect(await duringTurn(lc, { activityId: q.id, extendSec: 600 })).toBe(true);
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
  });

  it('a key revealed while the run is verified is in the settled event', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    advance(20_000);
    expect(await duringTurn(lc, { activityId: q.id, revealed: true })).toBe(true);
    const settled = await runInDurableObject(lc.stub, (_i, state) =>
      state.storage.sql.exec<{ data_json: string }>(`SELECT data_json FROM events WHERE type = 'activity.settled'`).toArray(),
    );
    expect(settled).toHaveLength(1);
    expect(JSON.parse(settled[0]?.data_json ?? '{}')).toMatchObject({ activity_id: q.id, revealed: true });
    expect(settled[0]?.data_json).toContain('"is_correct":true');
  });
});
