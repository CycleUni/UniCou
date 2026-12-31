/**
 * Statements the live area (questions, exams, public play) sends to Postgres per action, everything it causes included: the
 * request, the course's Durable Object and its background work (the Home nudge). As in ../perf-budget.test.ts each statement
 * counts toward the daily query allowance, BEGIN and COMMIT too, so a change that sends more has to raise the number on purpose.
 */
import { describe, expect, it } from 'vitest';
import { setQueryProbe } from '../../src/db';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { answer, clock, createQuestion, drainAlarms, liveCourse, opt, playQuestion, type LiveCourse, type Question } from '../helpers/live';
import { noHints } from '../helpers/statements';

noHints();

const APP = { 'X-UniCou-App': 'web/9.9.9' };
/** The Home nudge leaves 250 ms after the change (CourseLive HOME_NUDGE_DELAY_MS), in a scope of its own. */
const background = () => new Promise((r) => setTimeout(r, 500));

/** Every statement sent from the call until its background work is over. */
async function counted<T>(name: string, act: () => Promise<T>): Promise<{ result: T; sent: string[] }> {
  await background();
  const sent: string[] = [];
  setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
  try {
    const result = await act();
    await background();
    console.log(`statements ${name}: ${sent.length}`);
    return { result, sent };
  } finally {
    setQueryProbe(undefined);
  }
}

/** Runs the call, which must answer [status], and holds it to [budget] statements. */
async function budget(name: string, budgeted: number, status: number, send: () => Promise<Response>): Promise<Response> {
  const { result, sent } = await counted(name, send);
  expect.soft({ name, status: result.status }).toEqual({ name, status });
  expect.soft({ name, statements: sent.length }, sent.join('\n')).toEqual({ name, statements: budgeted });
  return result;
}

const staff = (lc: LiveCourse, method: string, path: string, body?: unknown) => () =>
  call(method, path, { headers: lc.staffHeaders, ...(body === undefined ? {} : { body }) });

const examBody = (over: Record<string, unknown> = {}) => ({
  kind: 'exam',
  title: 'E',
  status: 'ready',
  duration_sec: 3600,
  exam: { monitor: true },
  items: [{ type: 'single', prompt: 'q', points: 1, options: [{ label: 'A', is_correct: true }, { label: 'B' }] }],
  ...over,
});

describe('statements of the live area', () => {
  it('a question from open to review', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher] = lc.students;
    const mine = await bearer(s1);
    const q = await createQuestion(lc);
    const next = await createQuestion(lc);
    const a = `/activities/${q.id}`;
    await budget('open (first of the day)', 5, 200, staff(lc, 'POST', `${a}/open`));
    await budget('open (later)', 4, 200, staff(lc, 'POST', `/activities/${next.id}/open`));
    await budget('answer', 1, 200, () => answer(s1, q, { options: [opt(q, 'B')] }));
    await budget('my-response (live)', 1, 200, () => call('GET', `${a}/my-response`, { headers: mine }));
    await budget('slide page (live)', 1, 200, () => call('GET', `${a}/slide`, { headers: mine }));
    await budget('stats (live)', 1, 200, staff(lc, 'GET', `${a}/stats`));
    await budget('responses (live)', 2, 200, staff(lc, 'GET', `${a}/responses`));
    await budget('reveal (live)', 2, 200, staff(lc, 'PATCH', `${a}/live`, { revealed: true }));
    await budget('close', 3, 200, staff(lc, 'POST', `${a}/close`));
    const { sent } = await counted('settle', () => drainAlarms(lc.stub));
    expect.soft(sent.length, sent.join('\n')).toBe(6);
    await budget('my-response (closed)', 1, 200, () => call('GET', `${a}/my-response`, { headers: mine }));
    await budget('stats (closed)', 2, 200, staff(lc, 'GET', `${a}/stats`));
    await budget('responses (closed)', 2, 200, staff(lc, 'GET', `${a}/responses`));
    await budget('review', 2, 200, staff(lc, 'GET', `${a}/review`));
    const { items } = await (await staff(lc, 'GET', `/courses/${lc.cid}/class-sessions`)()).json<{ items: { id: string }[] }>();
    // The second: the answers. A wrong option marked with a misconception would take one more.
    await budget('class report', 2, 200, staff(lc, 'GET', `/courses/${lc.cid}/class-sessions/${items[0]?.id}/report`));
    await budget('hide (closed)', 2, 200, staff(lc, 'PATCH', `${a}/live`, { revealed: false }));
    await budget('reopen', 6, 200, staff(lc, 'POST', `${a}/open`));
    await staff(lc, 'POST', `${a}/close`)();
    await drainAlarms(lc.stub);
    await budget('reset', 5, 200, staff(lc, 'POST', `${a}/reset`));
  });

  it('writing questions', async () => {
    const lc = await liveCourse(1);
    const options = [{ label: 'A', is_correct: true }, { label: 'B' }];
    const items = Array.from({ length: 5 }, (_, i) => ({ type: 'single', prompt: `q${i}`, options }));
    const made = await budget(
      'create a set of 5',
      3,
      201,
      staff(lc, 'POST', `/courses/${lc.cid}/activities`, { kind: 'set', title: 'S', items }),
    );
    const set = await made.json<Question>();
    const a = `/activities/${set.id}`;
    await budget('edit its items', 3, 200, staff(lc, 'PUT', a, { rev: set.rev, items }));
    await budget('rename it', 2, 200, staff(lc, 'PUT', a, { rev: set.rev + 1, title: 'T' }));
    await budget('duplicate it', 3, 201, staff(lc, 'POST', `${a}/duplicate`));
    await budget('schedule it', 2, 200, staff(lc, 'PUT', `${a}/schedule`, { open_at: clock() + 3_600_000 }));
    await budget('unschedule it', 2, 200, staff(lc, 'DELETE', `${a}/schedule`));
    await budget('delete it', 2, 204, staff(lc, 'DELETE', a));
    await budget('quick question', 8, 201, staff(lc, 'POST', `/courses/${lc.cid}/quick`, { type: 'single' }));
  });

  it('an exam as a student', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const mine = { ...(await bearer(s1)), ...APP };
    const made = await call('POST', `/courses/${lc.cid}/activities`, { headers: lc.staffHeaders, body: examBody() });
    const e = await made.json<Question>();
    const a = `/activities/${e.id}`;
    await playQuestion(lc, e);
    const post = (path: string, body: unknown) => () =>
      call('POST', path, { headers: { ...mine, 'Idempotency-Key': crypto.randomUUID() }, body });
    await budget('exam: read the paper', 1, 200, () => call('GET', a, { headers: mine }));
    const device = { device_id: 'device-00000001', client: 'web' };
    const leave = (ms: number) => ({ kind: 'leave', id: crypto.randomUUID(), left_at: clock() - ms, returned_at: clock() });
    await budget(
      'exam: first device',
      6,
      200,
      post(`${a}/monitor-events`, { ...device, events: [{ id: 'o1', kind: 'open', at: clock() }] }),
    );
    // Every student sends one a minute: the session and the data state's row, nothing else.
    await budget('exam: a beat', 2, 200, post(`${a}/monitor-events`, { ...device, events: [{ id: 'b1', kind: 'beat', at: clock() }] }));
    // Or with the draft it saves in that minute: the paper's own row is read too, and Durable Object and Worker are asked once.
    await budget('exam: a draft with a beat', 2, 200, () =>
      call('PUT', `${a}/draft`, { headers: mine, body: { seq: 1, answers: [], beat: { device_id: device.device_id } } }),
    );
    await budget('exam: away', 3, 200, post(`${a}/monitor-events`, { ...device, events: [{ id: 'a1', kind: 'away', at: clock() }] }));
    await budget('exam: a leave', 3, 200, post(`${a}/monitor-events`, { ...device, events: [leave(1000)] }));
    await budget('exam: monitor (staff)', 2, 200, staff(lc, 'GET', `${a}/monitor`));
    await budget('exam: my-response (live)', 1, 200, () => call('GET', `${a}/my-response`, { headers: mine }));
    const answers = [{ item_id: e.items[0]?.id, answer: { options: [opt(e, 'A')] } }];
    // The second: a monitored paper's first hand-in, which nothing else in Postgres keeps (exam_monitor_beats).
    await budget('exam: hand in', 2, 200, post(`${a}/submission`, { answers }));
    await staff(lc, 'POST', `${a}/close`)();
    const { sent } = await counted('exam: settle', () => drainAlarms(lc.stub));
    // One of them keeps the version of a result already revealed (SDD §22.58.5).
    expect.soft(sent.length, sent.join('\n')).toBe(9);
    await budget('exam: my-response (closed)', 1, 200, () => call('GET', `${a}/my-response`, { headers: mine }));
  });

  it('a group question', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher] = lc.students;
    const mine = await bearer(s1);
    const group = { user_ids: lc.students.map((s) => s.id) };
    expect((await call('POST', `/courses/${lc.cid}/groups`, { headers: lc.staffHeaders, body: group })).status).toBe(201);
    const q = await createQuestion(lc, { answer_mode: 'group' });
    const a = `/activities/${q.id}`;
    await budget('group: open', 9, 200, staff(lc, 'POST', `${a}/open`));
    await budget('group: read the question', 1, 200, () => call('GET', a, { headers: mine }));
    await answer(s1, q, { options: [opt(q, 'B')] });
    await staff(lc, 'POST', `${a}/close`)();
    await drainAlarms(lc.stub);
    await budget('group: my-response (closed)', 1, 200, () => call('GET', `${a}/my-response`, { headers: mine }));
    await budget('group: responses (closed)', 2, 200, staff(lc, 'GET', `${a}/responses`));
  });

  it('public play', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    const code = await (
      await budget('public: switch on', 2, 200, staff(lc, 'PATCH', `/activities/${q.id}/public`, { enabled: true }))
    ).json<{ public_code: string }>();
    const joined = await budget('public: join', 3, 200, () =>
      call('POST', '/public/join', { body: { code: code.public_code, nickname: 'Guest' } }),
    );
    const { guest_token } = await joined.json<{ guest_token: string }>();
    const guest = { 'X-Guest-Token': guest_token };
    const a = `/public/activities/${q.id}`;
    await budget('public: read', 2, 200, () => call('GET', a, { headers: guest }));
    await budget('public: answer', 1, 200, () =>
      call('POST', `${a}/responses`, {
        headers: { ...guest, 'Idempotency-Key': crypto.randomUUID() },
        body: { item_id: q.items[0]?.id, answer: { options: [opt(q, 'B')] } },
      }),
    );
    await staff(lc, 'PATCH', `/activities/${q.id}/live`, { revealed: true })();
    await staff(lc, 'POST', `/activities/${q.id}/close`)();
    await drainAlarms(lc.stub);
    await budget('public: read (closed, revealed)', 4, 200, () => call('GET', a, { headers: guest }));
  });

  it('learning settings and rounds', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    const t = await createQuestion(lc);
    const a = `/activities/${q.id}`;
    await budget(
      'learning: link a transfer question',
      3,
      200,
      staff(lc, 'PUT', `${a}/learning`, { confidence: true, transfer_activity_id: t.id }),
    );
    await playQuestion(lc, q);
    await budget('learning: report', 1, 200, staff(lc, 'GET', `${a}/learning`));
    await budget('learning: discuss', 2, 200, staff(lc, 'POST', `${a}/rounds`, { action: 'discuss', discussion_sec: 60 }));
    await budget('learning: push the transfer question', 8, 200, staff(lc, 'POST', `${a}/transfer/push`));
  });

  it('grading a question for the class', async () => {
    const lc = await liveCourse(3);
    const items = [{ type: 'text', prompt: 'q', points: 5 }];
    const made = await call('POST', `/courses/${lc.cid}/activities`, { headers: lc.staffHeaders, body: examBody({ items }) });
    const e = await made.json<Question>();
    const a = `/activities/${e.id}`;
    await playQuestion(lc, e);
    const item = e.items[0]?.id ?? '';
    for (const s of lc.students) {
      const headers = { ...(await bearer(s)), ...APP, 'Idempotency-Key': crypto.randomUUID() };
      await call('POST', `${a}/submission`, { headers, body: { answers: [{ item_id: item, answer: { text: 'x' } }] } });
    }
    await staff(lc, 'POST', `${a}/close`)();
    await drainAlarms(lc.stub);
    const { results } = await (await staff(lc, 'GET', `${a}/responses`)()).json<{ results: { response_id: string }[] }>();
    expect(results).toHaveLength(3);
    // The same however many students: one UPDATE for all of them. The papers are locked in a statement of their own before the totals
    // (examScoresForSubmissions): with fewer, two graders at once lose a score. Same round trip.
    const grades = results.map((r, i) => ({ response_id: r.response_id, score: i + 0.5, rev: 0 }));
    // Two of each grade's statements are the published version's (SDD §22.58.5): the exam's lock first, the version last.
    const bulk = await budget('grade the class', 11, 200, staff(lc, 'POST', `${a}/grades:bulk`, { item_id: item, grades }));
    const graded = await bulk.json<{ updated: number; results: { response_id: string; score: number }[] }>();
    expect(new Map(graded.results.map((r) => [r.response_id, r.score]))).toEqual(new Map(grades.map((g) => [g.response_id, g.score])));
    await budget('grade one answer', 10, 200, staff(lc, 'PATCH', `/responses/${results[0]?.response_id}/grade`, { score: 2, rev: 1 }));
    await budget('exam statistics', 2, 200, staff(lc, 'GET', `${a}/exam-stats`));
    await budget('item analysis', 2, 200, staff(lc, 'GET', `${a}/item-analysis`));
  });

  it('Safe Exam Browser settings and launch', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const made = await call('POST', `/courses/${lc.cid}/activities`, { headers: lc.staffHeaders, body: examBody() });
    const a = `/activities/${(await made.json<Question>()).id}`;
    const settings = { mode: 'record', verify: 'config_key', bek: [], options: {} };
    await budget('seb: save the settings', 6, 200, staff(lc, 'PUT', `${a}/seb/settings`, settings));
    await budget('seb: read the settings', 3, 200, staff(lc, 'GET', `${a}/seb/settings`));
    const headers = { ...(await bearer(s1)), ...APP };
    await budget('seb: launch', 3, 200, () => call('POST', `${a}/seb/launch`, { headers }));
  });
});

describe('writes that must not apply', () => {
  it('a save of an outdated copy adds no questions next to the stored ones', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    const a = `/activities/${q.id}`;
    const items = [{ type: 'single', prompt: 'other', options: [{ label: 'A', is_correct: true }, { label: 'B' }] }];
    expect((await staff(lc, 'PUT', a, { rev: q.rev, title: 'T' })()).status).toBe(200);
    expect((await staff(lc, 'PUT', a, { rev: q.rev, items })()).status).toBe(409);
    const now = await (await staff(lc, 'GET', a)()).json<Question>();
    expect(now.items.map((i) => i.id)).toEqual(q.items.map((i) => i.id));
  });

  it('of two saves of the same copy at the same moment, only the one that is accepted leaves its questions', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    const save = (prompt: string) => {
      const items = [{ type: 'single', prompt, options: [{ label: 'A', is_correct: true }, { label: 'B' }] }];
      return staff(lc, 'PUT', `/activities/${q.id}`, { rev: q.rev, items })();
    };
    // The test clock stands still, so both write the same `updated_at` and `rev`: only their own UPDATE tells them apart.
    const prompts = ['one', 'two', 'three', 'four'];
    const saved = await Promise.all(prompts.map(save));
    expect(saved.map((r) => r.status).sort()).toEqual([200, 409, 409, 409]);
    const now = await (await staff(lc, 'GET', `/activities/${q.id}`)()).json<{ items: { prompt: string }[] }>();
    expect(now.items.map((i) => i.prompt)).toEqual([prompts[saved.findIndex((r) => r.status === 200)]]);
  });
});
