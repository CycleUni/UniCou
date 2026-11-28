/** Quick questions (T-QST-07, S-LIVE-10; SDD §9.2 POST /courses/{cid}/quick, §11.1 quick skips draft/ready). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { unwrap } from '../../src/services/live/liveClient';
import { call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { answer, connect, drainAlarms, liveCourse, type Question } from '../helpers/live';

async function quick(lc: { cid: string; staffHeaders: Record<string, string> }, body?: unknown, key?: string) {
  return call('POST', `/courses/${lc.cid}/quick`, {
    ...(body === undefined ? {} : { body }),
    headers: { ...lc.staffHeaders, ...(key ? { 'Idempotency-Key': key } : {}) },
  });
}

describe('one tap creates and opens (T-QST-07)', () => {
  it('an empty body opens a single-choice A–D question without a prompt', async () => {
    const lc = await liveCourse(1);
    const res = await quick(lc);
    expect(res.status).toBe(201);
    const q = await res.json<Question & { kind: string; title: string; ends_at: number | null }>();
    expect(q).toMatchObject({ kind: 'quick', status: 'open', run_no: 1 });
    expect(q.title).toMatch(/^快問快答 \d\d:\d\d$/);
    expect(q.items).toHaveLength(1);
    expect(q.items[0]?.type).toBe('single');
    expect(q.items[0]?.options.map((o) => [o.label, o.is_correct])).toEqual([
      ['A', false],
      ['B', false],
      ['C', false],
      ['D', false],
    ]);
    const row = await env.UNICOU_DB.prepare(`SELECT status, folder_id, class_session_id FROM activities WHERE id = ?`)
      .bind(q.id)
      .first<{ status: string; folder_id: string | null; class_session_id: string | null }>();
    expect(row?.status).toBe('open');
    expect(row?.folder_id).not.toBeNull(); // today's auto folder
    expect(row?.class_session_id).not.toBeNull();
  });

  it('multi with a key, text, duration and validation', async () => {
    const lc = await liveCourse(0);
    const m = await (await quick(lc, { type: 'multi', prompt: 'Pick', correct: ['A', 'C'], duration_sec: 30 })).json<Question>();
    expect(m.items[0]?.options.filter((o) => o.is_correct).map((o) => o.label)).toEqual(['A', 'C']);
    expect(m.ends_at).not.toBeNull();
    expect(m.title).toBe('Pick');
    const t = await (await quick(lc, { type: 'text' })).json<Question>();
    expect(t.items[0]).toMatchObject({ type: 'text', options: [] });
    const bad = await quick(lc, { type: 'single', correct: ['A', 'B'] });
    expect(await bad.json()).toMatchObject({
      error: { code: 'common.errValidation', fields: { correct: 'activities.validation.singleOneCorrect' } },
    });
    const bad2 = await quick(lc, { type: 'text', correct: ['A'] });
    expect(bad2.status).toBe(400);
    const bad3 = await quick(lc, { correct: ['E'] });
    expect(bad3.status).toBe(400);
    expect((await quick(lc, {}, 'not-a-uuid')).status).toBe(400);
  });

  it('students cannot create quick questions', async () => {
    const lc = await liveCourse(1);
    const res = await call('POST', `/courses/${lc.cid}/quick`, { headers: await bearer(lc.students[0] ?? lc.teacher) });
    expect(res.status).toBe(403);
  });
});

describe('optional Idempotency-Key', () => {
  it('a retry returns the same activity; a different body under the same key is a mismatch', async () => {
    const lc = await liveCourse(0);
    const key = crypto.randomUUID();
    const first = await quick(lc, { prompt: 'Same' }, key);
    expect(first.status).toBe(201);
    const a = await first.json<{ id: string }>();
    const again = await quick(lc, { prompt: 'Same' }, key);
    expect(again.status).toBe(200);
    expect(again.headers.get('Idempotent-Replayed')).toBe('true');
    expect((await again.json<{ id: string }>()).id).toBe(a.id);
    const n = await env.UNICOU_DB.prepare(`SELECT COUNT(*) AS n FROM activities WHERE course_id = ? AND kind = 'quick'`)
      .bind(lc.cid)
      .first<{ n: number }>();
    expect(n?.n).toBe(1);
    const other = await quick(lc, { prompt: 'Different' }, key);
    expect(await errCode(other)).toBe('common.errIdempotencyMismatch');
    // Without a key every tap is a new activity.
    expect((await quick(lc)).status).toBe(201);
    expect((await quick(lc)).status).toBe(201);
  });

  it('a retry finishes opening an activity whose first open failed', async () => {
    const lc = await liveCourse(0);
    const key = crypto.randomUUID();
    const first = await (await quick(lc, {}, key)).json<{ id: string }>();
    // Simulate "created but the open never happened": back to ready, DO copy gone.
    await call('POST', `/activities/${first.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    await env.UNICOU_DB.prepare(`UPDATE activities SET status = 'ready', flushed_at = NULL WHERE id = ?`).bind(first.id).run();
    const retry = await quick(lc, {}, key);
    expect(retry.status).toBe(200);
    expect(await retry.json()).toMatchObject({ id: first.id, status: 'open' });
  });
});

describe('student side (S-LIVE-10)', () => {
  it('students get activity.opened with kind quick, answer, and see the key only after reveal', async () => {
    const lc = await liveCourse(2);
    const s1 = lc.students[0] ?? lc.teacher;
    const { socket } = await connect(lc, s1);
    socket?.send('hello', { last_seq: 0 });
    const q = await (await quick(lc, { correct: ['B'] })).json<Question>();
    const opened = await socket?.next('activity.opened');
    expect(opened?.data).toMatchObject({ activity_id: q.id, kind: 'quick' });
    const items = opened?.data.items as { options: Record<string, unknown>[] }[];
    expect(items[0]?.options.every((o) => !('is_correct' in o))).toBe(true);

    const b = q.items[0]?.options[1]?.id ?? '';
    const res = await answer(s1, q, { options: [b] });
    expect(res.status).toBe(200);
    expect(await errCode(await answer(s1, q, { options: [b] }))).toBe('live.errAlreadyAnswered');

    // The quick question ends with the class (SDD §10.3.2).
    const end = await call('POST', `/courses/${lc.cid}/class-sessions/current/end`, { headers: lc.staffHeaders });
    expect((await end.json<{ closed: string[] }>()).closed).toContain(q.id);
    await drainAlarms(lc.stub);
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    const mine = await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s1) })
    ).json<{ source: string; results: { is_correct?: boolean }[] }>();
    expect(mine).toMatchObject({ source: 'd1', results: [{ is_correct: true }] });
    socket?.ws.close();
  });

  it('snapshot lists the open quick question with its kind', async () => {
    const lc = await liveCourse(1);
    const q = await (await quick(lc)).json<Question>();
    const snap = unwrap(await lc.stub.snapshot({ userId: lc.students[0]?.id ?? '', courseRole: 'student', displayName: '' }));
    expect(snap.activities.find((a) => a.activity_id === q.id)?.kind).toBe('quick');
  });
});

describe('key set at reveal time (PATCH /activities/{aid}/live `correct`)', () => {
  const myMark = async (q: Question, s: { id: string }) =>
    await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s) })
    ).json<{
      source: string;
      results: { is_correct?: boolean | null }[];
    }>();

  it('while open: set with the reveal, then change it; answers are re-marked and the key reaches D1', async () => {
    const lc = await liveCourse(2);
    const [s1, s2] = [lc.students[0] ?? lc.teacher, lc.students[1] ?? lc.teacher];
    const q = await (await quick(lc)).json<Question>();
    const [a, b] = [q.items[0]?.options[0]?.id ?? '', q.items[0]?.options[1]?.id ?? ''];
    expect((await answer(s1, q, { options: [b] })).status).toBe(200);
    expect((await answer(s2, q, { options: [a] })).status).toBe(200);

    const res = await call('PATCH', `/activities/${q.id}/live`, { body: { correct: ['B'], revealed: true }, headers: lc.staffHeaders });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ revealed: true, phase: 'open' });
    expect(await myMark(q, s1)).toMatchObject({ results: [{ is_correct: true }] });
    expect(await myMark(q, s2)).toMatchObject({ results: [{ is_correct: false }] });
    const keyRows = await env.UNICOU_DB.prepare(`SELECT label, is_correct FROM item_options WHERE item_id = ? ORDER BY sort`)
      .bind(q.items[0]?.id)
      .all<{ label: string; is_correct: number }>();
    expect(keyRows.results.filter((o) => o.is_correct === 1).map((o) => o.label)).toEqual(['B']);

    await call('PATCH', `/activities/${q.id}/live`, { body: { correct: ['A'] }, headers: lc.staffHeaders });
    expect(await myMark(q, s1)).toMatchObject({ results: [{ is_correct: false }] });
    expect(await myMark(q, s2)).toMatchObject({ results: [{ is_correct: true }] });

    // The flushed answers carry the new marks.
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    const marks = await env.UNICOU_DB.prepare(`SELECT user_id, is_correct FROM responses WHERE activity_id = ?`)
      .bind(q.id)
      .all<{ user_id: string; is_correct: number }>();
    expect(Object.fromEntries(marks.results.map((m) => [m.user_id, m.is_correct]))).toEqual({ [s1.id]: 0, [s2.id]: 1 });
  });

  it('after the end: the key and the marks change in D1, and course stats move on', async () => {
    const lc = await liveCourse(1);
    const s1 = lc.students[0] ?? lc.teacher;
    const q = await (await quick(lc, { type: 'multi' })).json<Question>();
    const [a, c] = [q.items[0]?.options[0]?.id ?? '', q.items[0]?.options[2]?.id ?? ''];
    expect((await answer(s1, q, { options: [a, c] })).status).toBe(200);
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    const rev = async () =>
      (await env.UNICOU_DB.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(lc.cid).first<{ stats_rev: number }>())?.stats_rev ??
      0;
    const before = await rev();

    const res = await call('PATCH', `/activities/${q.id}/live`, {
      body: { correct: ['A', 'C'], revealed: true },
      headers: lc.staffHeaders,
    });
    expect(res.status).toBe(200);
    expect(await myMark(q, s1)).toMatchObject({ source: 'd1', results: [{ is_correct: true }] });
    expect(await rev()).toBeGreaterThan(before);

    // Clearing the key: no mark at all (out of the correct-rate denominator).
    await call('PATCH', `/activities/${q.id}/live`, { body: { correct: [] }, headers: lc.staffHeaders });
    const row = await env.UNICOU_DB.prepare(`SELECT is_correct FROM responses WHERE activity_id = ?`)
      .bind(q.id)
      .first<{ is_correct: number | null }>();
    expect(row?.is_correct).toBeNull();
  });

  it('only quick choice questions; a single choice takes one letter', async () => {
    const lc = await liveCourse(0);
    const text = await (await quick(lc, { type: 'text' })).json<Question>();
    const t = await call('PATCH', `/activities/${text.id}/live`, { body: { correct: ['A'] }, headers: lc.staffHeaders });
    expect(await errCode(t)).toBe('live.errKindMismatch');
    const single = await (await quick(lc)).json<Question>();
    const two = await call('PATCH', `/activities/${single.id}/live`, { body: { correct: ['A', 'B'] }, headers: lc.staffHeaders });
    expect(await two.json()).toMatchObject({
      error: { code: 'common.errValidation', fields: { correct: 'activities.validation.singleOneCorrect' } },
    });
    const dup = await call('PATCH', `/activities/${single.id}/live`, { body: { correct: ['A', 'A'] }, headers: lc.staffHeaders });
    expect(dup.status).toBe(400);
    const students = await call('PATCH', `/activities/${single.id}/live`, {
      body: { correct: ['A'] },
      headers: await bearer((await liveCourse(1)).students[0] ?? lc.teacher),
    });
    expect(students.status).toBeGreaterThanOrEqual(403);
  });
});
