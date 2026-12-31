/**
 * GET /activities/{aid}/exam-entry: what the page before an exam shows. It must never start the paper, draw its
 * questions or quote one.
 */
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { advance, clock, drainAlarms, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';
import { d1 } from '../pg';

const choice = (prompt: string, draw_group: string | null = null) => ({
  type: 'single',
  prompt,
  points: 1,
  draw_group,
  options: [{ label: 'yes', is_correct: true }, { label: 'no' }],
});

async function createExam(lc: LiveCourse, over: Record<string, unknown> = {}): Promise<{ id: string }> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Final', items: [choice('Secret one?'), choice('Secret two?')], duration_sec: 600, ...over },
    headers: lc.staffHeaders,
  });
  if (res.status !== 201) throw new Error(`createExam ${res.status} ${await res.text()}`);
  return res.json();
}

const play = (lc: LiveCourse, q: { id: string }) => playQuestion(lc, q as Question);
const entry = async (q: { id: string }, s: TestUser) => call('GET', `/activities/${q.id}/exam-entry`, { headers: await bearer(s) });
const open = async (q: { id: string }, s: TestUser) => call('GET', `/activities/${q.id}`, { headers: await bearer(s) });
const first = (lc: LiveCourse) => lc.students[0] as TestUser;

interface MineJson {
  submission: { status: string; started_at: number } | null;
}
const mine = async (q: { id: string }, s: TestUser) =>
  (await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s) })).json<MineJson>();

describe('GET /activities/{aid}/exam-entry', () => {
  it('says who the student is and what the exam is, without a question', async () => {
    const lc = await liveCourse(1);
    const s = first(lc);
    await d1.prepare(`UPDATE course_members SET student_no = 'S001' WHERE course_id = ? AND user_id = ?`).bind(lc.cid, s.id).run();
    const q = await createExam(lc, { exam: { monitor: true, monitor_fullscreen: true } });
    await play(lc, q);
    const res = await entry(q, s);
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    const text = await res.text();
    const user = await d1.prepare(`SELECT email, display_name FROM users WHERE id = ?`).bind(s.id).first<Record<string, string>>();
    const course = await d1.prepare(`SELECT title FROM courses WHERE id = ?`).bind(lc.cid).first<{ title: string }>();
    const body = JSON.parse(text) as { ends_at: number };
    expect(body).toEqual({
      state: 'ready',
      run_no: 1,
      title: 'Final',
      course_title: course?.title,
      display_name: user?.display_name,
      student_no: 'S001',
      email: user?.email,
      question_count: 2,
      ends_at: body.ends_at,
      timing: 'class',
      duration_sec: 600,
      latest_end_at: null,
      monitor: true,
      monitor_fullscreen: true,
      cover_on_blur: false,
      watermark: false,
    });
    expect(body.ends_at).toBeGreaterThan(clock());
    expect(text).not.toContain('Secret');
  });

  it('never starts the paper; opening it does, and the start time is that moment', async () => {
    const lc = await liveCourse(1);
    const s = first(lc);
    const q = await createExam(lc);
    await play(lc, q);
    expect(await (await entry(q, s)).json()).toMatchObject({ state: 'ready' });
    expect((await mine(q, s)).submission).toBeNull();
    advance(30_000);
    const at = clock();
    expect((await open(q, s)).status).toBe(200);
    expect((await mine(q, s)).submission?.started_at).toBeGreaterThanOrEqual(at);
    expect(await (await entry(q, s)).json()).toMatchObject({ state: 'started' });
  });

  it('handed in, then over', async () => {
    const lc = await liveCourse(2);
    const [s, never] = lc.students as [TestUser, TestUser];
    const q = await createExam(lc);
    await play(lc, q);
    await open(q, s);
    const sent = await call('POST', `/activities/${q.id}/submission`, {
      body: { answers: [] },
      headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(sent.status).toBe(200);
    expect(await (await entry(q, s)).json()).toMatchObject({ state: 'submitted' });
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    const history = (on: boolean) =>
      d1
        .prepare(`UPDATE courses SET student_history_enabled = ? WHERE id = ?`)
        .bind(on ? 1 : 0, lc.cid)
        .run();
    await history(true);
    const res = await entry(q, never);
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ state: 'unavailable', ends_at: null });
    // Without history, a closed exam is not there for a student.
    await history(false);
    expect((await entry(q, never)).status).toBe(404);
  });

  it('an exam not open yet is as unknown as its paper', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc);
    expect((await entry(q, first(lc))).status).toBe(404);
  });

  it('counts the questions one student gets, and does not draw them', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc, {
      items: [choice('fixed'), choice('a1', 'a'), choice('a2', 'a'), choice('a3', 'a')],
      exam: { draw_groups: [{ key: 'a', title: 'Pool A', pick: 2 }] },
    });
    await play(lc, q);
    const text = await (await entry(q, first(lc))).text();
    expect(JSON.parse(text)).toMatchObject({ state: 'ready', question_count: 3 });
    expect(text).not.toContain('Pool A');
    expect((await mine(q, first(lc))).submission).toBeNull();
  });

  it('an extension moves the student’s own deadline', async () => {
    const lc = await liveCourse(2);
    const [s, other] = lc.students as [TestUser, TestUser];
    const q = await createExam(lc);
    await play(lc, q);
    const put = await call('PUT', `/activities/${q.id}/windows/${s.id}`, {
      body: { extra_sec: 300, reason: 'leave' },
      headers: lc.staffHeaders,
    });
    expect(put.status).toBe(200);
    const own = await (await entry(q, s)).json<{ ends_at: number }>();
    const usual = await (await entry(q, other)).json<{ ends_at: number }>();
    expect(own.ends_at - usual.ends_at).toBe(300_000);
  });

  it('a make-up: not yet, then ready until its own end, even before anything has reopened the exam', async () => {
    const lc = await liveCourse(1);
    const s = first(lc);
    const q = await createExam(lc);
    await play(lc, q);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    const starts = clock() + 60_000;
    const put = await call('PUT', `/activities/${q.id}/windows/${s.id}`, {
      body: { makeup_starts_at: starts, makeup_ends_at: starts + 600_000, reason: 'leave' },
      headers: lc.staffHeaders,
    });
    expect(put.status).toBe(200);
    expect(await (await entry(q, s)).json()).toMatchObject({ state: 'unavailable' });
    advance(61_000);
    expect(await (await entry(q, s)).json()).toMatchObject({ state: 'ready', ends_at: starts + 600_000 });
    expect((await open(q, s)).status).toBe(200);
    expect(await (await entry(q, s)).json()).toMatchObject({ state: 'started' });
  });

  it.each([
    ['in an archived course', (lc: LiveCourse) => d1.prepare(`UPDATE courses SET archived_at = ? WHERE id = ?`).bind(clock(), lc.cid)],
    [
      'of an exam whose results were revealed',
      (_lc: LiveCourse, q: { id: string }) => d1.prepare(`UPDATE activities SET first_revealed_at = ? WHERE id = ?`).bind(clock(), q.id),
    ],
  ])('a due make-up %s cannot be started, as its paper does not open', async (_name, change) => {
    const lc = await liveCourse(1);
    const s = first(lc);
    const q = await createExam(lc);
    await play(lc, q);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    const starts = clock() + 60_000;
    const put = await call('PUT', `/activities/${q.id}/windows/${s.id}`, {
      body: { makeup_starts_at: starts, makeup_ends_at: starts + 600_000, reason: 'leave' },
      headers: lc.staffHeaders,
    });
    expect(put.status).toBe(200);
    advance(61_000);
    expect(await (await entry(q, s)).json()).toMatchObject({ state: 'ready' });
    await change(lc, q).run();
    expect(await (await entry(q, s)).json()).toMatchObject({ state: 'unavailable', ends_at: null });
    expect(await (await open(q, s)).json()).toMatchObject({ status: 'closed' });
    expect((await mine(q, s)).submission).toBeNull();
  });

  it('hides a title taken from a question', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc);
    await d1.prepare(`UPDATE activities SET title = ? WHERE id = ?`).bind('Secret one?', q.id).run();
    await play(lc, q);
    expect(await (await entry(q, first(lc))).text()).not.toContain('Secret');
  });

  it('any other activity only says that it is not an exam', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc, {
      kind: 'question',
      title: 'Quick check',
      items: [choice('Secret one?')].map(({ points: _p, draw_group: _d, ...i }) => i),
    });
    await play(lc, q);
    expect(await (await entry(q, first(lc))).json()).toEqual({ state: 'not_exam' });
  });
});
