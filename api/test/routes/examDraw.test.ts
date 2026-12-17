import { d1 } from '../pg';
/**
 * T-EXAM-13 per-student draws (SDD §22.32.2): edit rules, the paper drawn in the DO and kept (`assigned_json`, also on a
 * reopen), nothing of the pool reaching a student, unassigned answers refused, `exam_item_assignments`, `drawn_count`, items
 * per student as every statistic's denominator. Also the minimum App version (SDD §22.32.5 #4) and the monitor's post-hand-in
 * rules (#3).
 */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { sql } from 'drizzle-orm';
import { describe, expect, it } from 'vitest';
import { createDb } from '../../src/db';
import { paperShape } from '../../src/durable-objects/live/policies/exam';
import { applicableItems, pointsPerStudent } from '../../src/services/stats/applicable';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { advance, drainAlarms, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';

interface Item {
  id: string;
  type: string;
  draw_group?: string | null;
  points: number;
  options: { id: string; label: string }[];
}
interface Exam {
  id: string;
  rev: number;
  items: Item[];
  total_points: number;
  items_per_student: number;
}

const choice = (prompt: string, group: string | null, points = 2) => ({
  type: 'single',
  prompt,
  points,
  draw_group: group,
  options: [{ label: 'yes', is_correct: true }, { label: 'no' }],
});
const ITEMS = [choice('fixed', null, 4), choice('a1', 'a'), choice('a2', 'a'), choice('a3', 'a')];
const DRAW = { draw_groups: [{ key: 'a', title: 'Pool A', pick: 2 }] };

async function createExam(lc: LiveCourse, over: Record<string, unknown> = {}, items: unknown[] = ITEMS) {
  return call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Drawn', items, exam: DRAW, ...over },
    headers: lc.staffHeaders,
  });
}

const yes = (it: Item) => it.options.find((o) => o.label === 'yes')?.id ?? '';

async function handIn(s: TestUser, q: { id: string }, items: Item[], h: Record<string, string> = {}) {
  return call('POST', `/activities/${q.id}/submission`, {
    body: { answers: items.map((it) => ({ item_id: it.id, answer: { options: [yes(it)] } })) },
    headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID(), ...h },
  });
}

describe('draw groups: editing (T-EXAM-13)', () => {
  it('per-student total and items; group points, pick and keys are checked', async () => {
    const lc = await liveCourse(0);
    const res = await createExam(lc);
    expect(res.status).toBe(201);
    const q = await res.json<Exam>();
    expect(q).toMatchObject({ total_points: 8, items_per_student: 3, exam: { draw_groups: [{ key: 'a', title: 'Pool A', pick: 2 }] } });
    expect(q.items.map((i) => i.draw_group)).toEqual([null, 'a', 'a', 'a']);
    const fields = async (over: Record<string, unknown>, items: unknown[] = ITEMS) =>
      (await (await createExam(lc, over, items)).json<{ error: { fields?: Record<string, string> } }>()).error.fields;
    expect(await fields({}, [...ITEMS.slice(0, 3), choice('a3', 'a', 3)])).toMatchObject({
      'exam.draw_groups.0': 'exam.validation.drawPoints',
    });
    expect(await fields({ exam: { draw_groups: [{ key: 'a', pick: 4 }] } })).toMatchObject({
      'exam.draw_groups.0.pick': 'exam.validation.drawPick',
    });
    expect(await fields({ exam: { draw_groups: [{ key: 'b', pick: 1 }] } })).toMatchObject({
      'items.1.draw_group': 'exam.validation.drawGroupUnknown',
    });
    expect(await fields({ exam: { draw_groups: [{ key: 'A!', pick: 1 }] } })).toMatchObject({
      'exam.draw_groups.0.key': 'exam.validation.drawGroups',
    });
    expect(
      await fields({
        exam: {
          draw_groups: [
            { key: 'a', pick: 1 },
            { key: 'a', pick: 1 },
          ],
        },
      }),
    ).toMatchObject({ 'exam.draw_groups': 'exam.validation.drawGroups' });
    // Another kind takes no draw group.
    const set = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { kind: 'set', items: [{ type: 'text', prompt: 'x', draw_group: 'a' }] },
      headers: lc.staffHeaders,
    });
    expect((await set.json<{ error: { fields?: Record<string, string> } }>()).error.fields).toMatchObject({
      'items.0.draw_group': 'exam.validation.drawGroupUnknown',
    });
  });

  it('the SQL items / points per student equal paperShape()', async () => {
    const lc = await liveCourse(0);
    const q = await (await createExam(lc)).json<Exam>();
    const db = createDb(env.UNICOU_DB);
    const [row] = await db.execute<{ n: number; p: number }>(sql`SELECT ${applicableItems(q.id)} AS n, ${pointsPerStudent(q.id)} AS p`);
    const shape = paperShape(q.items, DRAW.draw_groups);
    expect(row).toEqual({ n: shape.items_per_student, p: shape.total_points });
  });
});

describe('draws while playing (T-EXAM-13)', () => {
  it('each student gets their own paper, kept on a reopen; the pool never leaks; statistics use items per student', async () => {
    const lc = await liveCourse(3);
    const [s1 = lc.teacher, s2 = lc.teacher, s3 = lc.teacher] = lc.students;
    const q = await (await createExam(lc, { duration_sec: 600 })).json<Exam>();
    await playQuestion(lc, q as unknown as Question);
    // activity.opened carries no items for a drawing exam.
    const opened = await runInDurableObject(lc.stub, (_i, state) =>
      state.storage.sql.exec<{ data_json: string }>(`SELECT data_json FROM events WHERE type = 'activity.opened'`).toArray(),
    );
    expect(opened.map((e) => (JSON.parse(e.data_json) as { items?: unknown[] }).items)).toEqual([[]]);

    const view = async (s: TestUser) => (await call('GET', `/activities/${q.id}`, { headers: await bearer(s) })).json<Exam>();
    const p1 = await view(s1);
    const p2 = await view(s2);
    expect(p1.items).toHaveLength(3);
    expect(p1.items.some((i) => i.draw_group !== undefined)).toBe(false); // students never see the pool's groups
    expect((p1 as unknown as { exam: Record<string, unknown> }).exam).not.toHaveProperty('draw_groups'); // nor the groups themselves
    expect((await view(s1)).items.map((i) => i.id).sort()).toEqual(p1.items.map((i) => i.id).sort());
    const fixedId = q.items[0]?.id;
    expect(p1.items.map((i) => i.id)).toContain(fixedId);
    // An item not drawn for s1 is refused, the whole paper with it.
    const notMine = q.items.find((i) => !p1.items.some((x) => x.id === i.id));
    expect(notMine).toBeDefined();
    expect(await errCode(await handIn(s1, q, [...p1.items, notMine as Item]))).toBe('exam.errItemNotAssigned');
    expect((await handIn(s1, q, p1.items)).status).toBe(200);
    expect((await handIn(s2, q, p2.items)).status).toBe(200);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);

    const assigned = async (s: TestUser) =>
      (
        await d1
          .prepare(`SELECT assigned_json FROM submissions WHERE activity_id = ? AND respondent_key = ?`)
          .bind(q.id, `u:${s.id}`)
          .first<{ assigned_json: string | null }>()
      )?.assigned_json;
    const a1 = await assigned(s1);
    expect(JSON.parse(a1 ?? '[]')).toHaveLength(3);
    const rows = await d1
      .prepare(`SELECT user_id, item_id, draw_group FROM exam_item_assignments WHERE activity_id = ?`)
      .bind(q.id)
      .all<{ user_id: string; draw_group: string }>();
    expect(rows.results).toHaveLength(4); // 2 drawn items × 2 papers; fixed items are not stored
    expect(new Set(rows.results.map((r) => r.draw_group))).toEqual(new Set(['a']));

    // exam-stats: who drew what; the correct rate is over the drawers' hand-ins.
    const stats = await (
      await call('GET', `/activities/${q.id}/exam-stats`, { headers: lc.staffHeaders })
    ).json<{
      total_points: number;
      items_per_student: number;
      items: { item_id: string; drawn_count: number; assigned_submitted_count: number; correct_rate: number | null }[];
    }>();
    expect(stats).toMatchObject({ total_points: 8, items_per_student: 3 });
    expect(stats.items[0]).toMatchObject({ drawn_count: 2, assigned_submitted_count: 2, correct_rate: 1 });
    expect(stats.items.slice(1).reduce((n, i) => n + i.drawn_count, 0)).toBe(4);
    for (const i of stats.items.slice(1)) if (i.assigned_submitted_count > 0) expect(i.correct_rate).toBe(1);

    // Items per student: s3 never opened it and still owes 3 items (not 4).
    const students = await (
      await call('GET', `/courses/${lc.cid}/stats/students`, { headers: lc.staffHeaders })
    ).json<{
      results: { user_id: string; total_items: number; answered: number }[];
    }>();
    for (const r of students.results) expect(r.total_items).toBe(3);
    expect(students.results.find((r) => r.user_id === s3.id)).toMatchObject({ answered: 0 });
    const folders = await (
      await call('GET', `/courses/${lc.cid}/stats/folders`, { headers: lc.staffHeaders })
    ).json<{
      results: { items: number }[];
    }>();
    expect(folders.results[0]?.items).toBe(3);

    // A reopen restores the same paper (no new draw).
    expect((await call('POST', `/activities/${q.id}/open`, { body: {}, headers: lc.staffHeaders })).status).toBe(200);
    expect((await view(s1)).items.map((i) => i.id).sort()).toEqual(p1.items.map((i) => i.id).sort());
    expect((await call('POST', `/activities/${q.id}/close`, { body: { force: true }, headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    expect(await assigned(s1)).toBe(a1);
  });
});

describe('copying a drawing exam (SDD §22.32.8)', () => {
  it('draw groups and item groups travel; windows do not', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await (await createExam(lc)).json<Exam>();
    const put = await call('PUT', `/activities/${q.id}/windows/${s.id}`, {
      body: { extra_sec: 60, reason: 'accommodation' },
      headers: lc.staffHeaders,
    });
    expect(put.status).toBe(200);
    const dst = await (await call('POST', '/courses', { body: { title: 'Copy target' }, headers: lc.staffHeaders })).json<{ id: string }>();
    const res = await call('POST', `/courses/${dst.id}/copy-activities`, {
      headers: lc.staffHeaders,
      body: { source_course_id: lc.cid, activity_ids: [q.id] },
    });
    expect(res.status).toBe(201);
    const [copy] = (await res.json<{ results: { id: string }[] }>()).results;
    const full = await (await call('GET', `/activities/${copy?.id ?? ''}`, { headers: lc.staffHeaders })).json<Exam & { exam: unknown }>();
    expect(full.exam).toMatchObject(DRAW);
    expect(full.items.map((i) => i.draw_group)).toEqual([null, 'a', 'a', 'a']);
    expect(full.total_points).toBe(8);
    const w = await d1
      .prepare(`SELECT COUNT(*) AS n FROM exam_windows WHERE activity_id = ?`)
      .bind(copy?.id ?? '')
      .first<{ n: number }>();
    expect(w?.n).toBe(0);
  });
});

describe('minimum App version (SDD §22.32.5 #4)', () => {
  it('a drawing exam asks for the App version on opening; the hand-in is never checked', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await (await createExam(lc)).json<Exam>();
    await playQuestion(lc, q as unknown as Question);
    const e = testEnv({ EXAM_MIN_APP_VERSION: '2.0.0' });
    const get = async (h: Record<string, string>) =>
      call('GET', `/activities/${q.id}`, { headers: { ...(await bearer(s)), ...h }, env: e });
    const old = await get({});
    expect(old.status).toBe(426);
    expect(await old.json()).toMatchObject({ error: { code: 'exam.errAppUpdateRequired', min_version: '2.0.0' } });
    expect((await get({ 'X-UniCou-App': 'ios/1.9.9+3' })).status).toBe(426);
    const ok = await get({ 'X-UniCou-App': 'web/2.0.0+12' });
    expect(ok.status).toBe(200);
    const paper = await ok.json<Exam>();
    const hand = await call('POST', `/activities/${q.id}/submission`, {
      body: { answers: paper.items.map((it) => ({ item_id: it.id, answer: { options: [yes(it)] } })) },
      headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
      env: e,
    });
    expect(hand.status).toBe(200);
    // An exam without proctoring, draws or windows never asks.
    const plain = await (await createExam(lc, { exam: {} }, [choice('fixed', null)])).json<Exam>();
    await playQuestion(lc, plain as unknown as Question);
    expect((await call('GET', `/activities/${plain.id}`, { headers: await bearer(s), env: e })).status).toBe(200);
    // /config tells the App.
    expect(await (await call('GET', '/config', { env: e })).json()).toMatchObject({ exam_min_app_version: '2.0.0' });
  });
});

describe('monitor after the hand-in (SDD §22.32.5 #3)', () => {
  it('takes events for 60 s after the hand-in, then refuses; a revisable paper takes them while open', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    for (const allow of [false, true]) {
      const q = await (await createExam(lc, { allow_revise: allow, exam: { monitor: true } }, [choice('fixed', null)])).json<Exam>();
      await playQuestion(lc, q as unknown as Question);
      const paper = await (await call('GET', `/activities/${q.id}`, { headers: await bearer(s) })).json<Exam>();
      const send = async () =>
        call('POST', `/activities/${q.id}/monitor-events`, {
          body: { device_id: 'd1', events: [{ id: crypto.randomUUID(), kind: 'leave', left_at: 1, returned_at: 2 }] },
          headers: await bearer(s),
        });
      expect((await send()).status).toBe(200);
      expect((await handIn(s, q, paper.items)).status).toBe(200);
      expect((await send()).status).toBe(200);
      advance(61_000);
      const late = await send();
      if (allow) expect(late.status).toBe(200);
      else expect(await errCode(late)).toBe('exam.errMonitorSubmitted');
    }
  });
});
