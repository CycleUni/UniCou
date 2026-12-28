import { d1 } from '../pg';
/**
 * Spaced review of missed questions and the daily study reminder (SDD §22.52): the schedule through the API, and
 * every way a question must NOT reach the review.
 */
import { describe, expect, it } from 'vitest';
import { studyRemindersJob } from '../../src/jobs/studyReminders';
import { env } from 'cloudflare:workers';
import { createDb } from '../../src/db';
import { runRead } from '../../src/db/read';
import { now } from '../../src/lib/time';
import { reviewCountsRead } from '../../src/services/learning/review';
import { pushContent, type DeliverItem } from '../../src/services/notify/push';
import { call, errCode, fakeQueue, pushItems, testEnv } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  advance,
  answer,
  createQuestion,
  drainAlarms,
  liveCourse,
  opt,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';

const DAY = 86_400_000;
const PROMPT = 'REVIEW-PROMPT';

interface Item {
  item_id: string;
  prompt: string;
  reason: string;
  due_at: number | null;
  options: { id: string; label: string; is_correct?: boolean }[];
  my_option_ids?: string[];
}
interface Queue_ {
  due_count: number;
  scheduled_count: number;
  learned_count: number;
  next_due_at: number | null;
  items: Item[];
}

const get = async <T>(s: TestUser, path: string): Promise<T> => {
  const res = await call('GET', path, { headers: await bearer(s) });
  if (res.status !== 200) throw new Error(`${res.status} ${await res.text()}`);
  return res.json<T>();
};
const queue = (s: TestUser) => get<Queue_>(s, '/me/review/queue');
const book = (s: TestUser) => get<{ total: number; items: Item[] }>(s, '/me/review/book');
const review = async (s: TestUser, itemId: string, options: string[]) =>
  call('POST', `/me/review/items/${itemId}`, { body: { options }, headers: await bearer(s) });

/** Moves the clock and signs the teacher in again (their token is short-lived). */
async function later(lc: LiveCourse, ms: number) {
  advance(ms);
  lc.staffHeaders = await bearer(lc.teacher);
}

async function close(lc: LiveCourse, q: { id: string }) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
}
async function reveal(lc: LiveCourse, q: { id: string }, revealed = true) {
  expect((await call('PATCH', `/activities/${q.id}/live`, { body: { revealed }, headers: lc.staffHeaders })).status).toBe(200);
}

/** A question every student answers wrong (B is right), closed; not yet revealed. */
async function missed(lc: LiveCourse, over: Record<string, unknown> = {}, item: Record<string, unknown> = {}): Promise<Question> {
  const q = await createQuestion(lc, over, { prompt: PROMPT, ...item });
  await playQuestion(lc, q);
  for (const s of lc.students) expect((await answer(s, q, { options: [opt(q, 'A')] })).status).toBe(200);
  await close(lc, q);
  return q;
}

const nothing = async (s: TestUser) => {
  const all = [await queue(s), await book(s)];
  expect(all[0]).toMatchObject({ due_count: 0, scheduled_count: 0, items: [] });
  expect(all[1]).toMatchObject({ total: 0, items: [] });
  expect(JSON.stringify(all)).not.toContain(PROMPT);
};

describe('spaced review', () => {
  it('queues a mistake after a day, checks it, and spaces it out until learned', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    const q = await missed(lc);
    const item = q.items[0]?.id ?? '';
    await reveal(lc, q);

    let list = await queue(s);
    expect(list).toMatchObject({ due_count: 0, scheduled_count: 1 });
    const early = await review(s, item, [opt(q, 'B')]);
    expect([early.status, await errCode(early)]).toEqual([409, 'review.errNotDue']);

    await later(lc, DAY);
    list = await queue(s);
    expect(list).toMatchObject({ due_count: 1, items: [{ item_id: item, prompt: PROMPT, reason: 'wrong' }] });
    // The queue never carries the key; the book does.
    expect(JSON.stringify(list)).not.toContain('is_correct');
    expect((await book(s)).items[0]).toMatchObject({ my_option_ids: [opt(q, 'A')] });

    const wrong = await (await review(s, item, [opt(q, 'C')])).json<Record<string, unknown>>();
    expect(wrong).toMatchObject({ correct: false, correct_option_ids: [opt(q, 'B')], step: 0, due_at: now() + DAY });
    expect((await review(s, item, [opt(q, 'B')])).status).toBe(409);

    for (const [step, wait] of [
      [1, 3],
      [2, 7],
    ] as const) {
      await later(lc, (step === 1 ? 1 : 3) * DAY);
      const r = await (await review(s, item, [opt(q, 'B')])).json<Record<string, unknown>>();
      expect(r).toMatchObject({ correct: true, step, due_at: now() + wait * DAY, learned: false });
    }
    await later(lc, 7 * DAY);
    expect(await (await review(s, item, [opt(q, 'B')])).json()).toMatchObject({ correct: true, learned: true, due_at: null });
    expect(await queue(s)).toMatchObject({ due_count: 0, scheduled_count: 0, learned_count: 1 });
    // Reviewing never changes the class answer.
    const mine = await get<{ results: { is_correct: boolean }[] }>(s, `/activities/${q.id}/my-response`);
    expect(mine.results[0]?.is_correct).toBe(false);
  });

  it('counts for Home in the database exactly what the queue counts, and reads no answer for it', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    const db = createDb(env.UNICOU_DB);
    /** An answer as it was stored, one question each: [what, is_correct, answer_json, where its review stands]. */
    const cases: [string, 0 | 1, Record<string, unknown>, { step: number; due: number | null; run?: number }?][] = [
      ['wrong', 0, {}],
      ['wrong but sure', 0, { confidence: 'sure' }],
      ['right', 1, {}],
      ['right and sure', 1, { confidence: 'sure' }],
      ['right, unsure', 1, { confidence: 'unsure' }],
      ['right, a guess', 1, { confidence: 'guess' }],
      ['sure after a doubted first vote', 1, { confidence: 'sure', first: { options: [], confidence: 'guess' }, revoted: true }],
      ['text JSON can hold and Postgres cannot', 1, { confidence: 'guess', reason: '\0 \ud800 \\u0000 "confidence":"sure"' }],
      ['reviewed, due later', 0, {}, { step: 1, due: 5 * DAY }],
      ['reviewed, due again', 0, {}, { step: 0, due: 2 * DAY }],
      ['learned', 0, {}, { step: 3, due: null }],
      ['learned in a run before this one', 0, {}, { step: 3, due: null, run: 99 }],
      ['reviewed, then right and sure after all', 1, { confidence: 'sure' }, { step: 1, due: DAY }],
    ];
    const start = now();
    for (const [title, correct, stored, state] of cases) {
      const q = await missed(lc, { title });
      await reveal(lc, q);
      const item = q.items[0]?.id;
      await d1
        .prepare('UPDATE responses SET is_correct = ?, answer_json = ?, submitted_at = ? WHERE item_id = ?')
        .bind(correct, JSON.stringify({ options: [], ...stored }), start, item)
        .run();
      if (state)
        await d1
          .prepare('INSERT INTO review_states (user_id, item_id, run_no, step, due_at, reviewed_at) VALUES (?, ?, ?, ?, ?, ?)')
          .bind(s.id, item, state.run ?? 1, state.step, state.due === null ? null : start + state.due, start)
          .run();
    }
    const counts = () => runRead(db, reviewCountsRead(db, s.id));
    const queued = async () => {
      const { items: _, ...rest } = await queue(s);
      return rest;
    };
    const seen = [await counts()];
    expect(seen[0]).toEqual(await queued());
    for (const days of [1, 1, 1, 2]) {
      await later(lc, days * DAY);
      seen.push(await counts());
      expect(seen.at(-1)).toEqual(await queued());
    }
    expect(seen.map((c) => [c.due_count, c.scheduled_count, c.learned_count])).toEqual([
      [0, 8, 1],
      [3, 5, 1],
      [4, 4, 1],
      [7, 1, 1],
      [8, 0, 1],
    ]);
    expect(seen.map((c) => c.next_due_at)).toEqual([start + DAY, start + 2 * DAY, start + 3 * DAY, start + 5 * DAY, null]);

    const rows = (await Promise.all(reviewCountsRead(db, s.id).statements)).flat();
    expect(rows).toHaveLength(1);
    expect(JSON.stringify(rows)).not.toContain('options');
  });

  it('counts zeros for somebody who has answered nothing', async () => {
    const lc = await liveCourse(1);
    const db = createDb(env.UNICOU_DB);
    expect(await runRead(db, reviewCountsRead(db, lc.students[0]?.id ?? ''))).toEqual({
      due_count: 0,
      scheduled_count: 0,
      learned_count: 0,
      next_due_at: null,
    });
  });

  it('gives the calibration page the same dates as the queue', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    const q = await createQuestion(lc);
    await call('PUT', `/activities/${q.id}/learning`, { body: { confidence: true }, headers: lc.staffHeaders });
    await playQuestion(lc, q);
    await call('POST', `/activities/${q.id}/responses`, {
      body: { item_id: q.items[0]?.id, answer: { options: [opt(q, 'A')] }, confidence: 'sure' },
      headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
    });
    await close(lc, q);
    await reveal(lc, q);
    const dates = async () => (await get<{ reviews: { due_at: number }[] }>(s, `/courses/${lc.cid}/my-calibration`)).reviews;
    await later(lc, DAY);
    expect((await dates())[0]?.due_at).toBe((await queue(s)).items[0]?.due_at);
    await review(s, q.items[0]?.id ?? '', [opt(q, 'B')]);
    expect((await dates())[0]?.due_at).toBe((await queue(s)).next_due_at);
  });

  it('keeps an anonymous answer off both the queue and the calibration list', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    const q = await createQuestion(lc, { anonymous: true });
    await call('PUT', `/activities/${q.id}/learning`, { body: { confidence: true }, headers: lc.staffHeaders });
    await playQuestion(lc, q);
    await call('POST', `/activities/${q.id}/responses`, {
      body: { item_id: q.items[0]?.id, answer: { options: [opt(q, 'A')] }, confidence: 'sure' },
      headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
    });
    await close(lc, q);
    await reveal(lc, q);
    await later(lc, DAY);
    expect((await get<{ reviews: unknown[] }>(s, `/courses/${lc.cid}/my-calibration`)).reviews).toEqual([]);
    expect((await queue(s)).due_count).toBe(0);
  });

  it('counts spellings of one misconception together', async () => {
    const lc = await liveCourse(6);
    const options = [
      { label: 'A', misconception: '質量=重量' },
      { label: 'C', misconception: '質量＝重量' },
      { label: 'B', is_correct: true },
    ];
    const q = await createQuestion(lc, {}, { options });
    await playQuestion(lc, q);
    for (const [i, s] of lc.students.entries()) await answer(s, q, { options: [opt(q, i < 4 ? 'A' : 'C')] });
    await close(lc, q);
    const res = await call('GET', `/courses/${lc.cid}/review-hotspots`, { headers: lc.staffHeaders });
    expect((await res.json<{ items: unknown[] }>()).items).toMatchObject([{ misconceptions: [{ picks: 6 }] }]);
  });

  it('shows nothing until the question is closed and its answer revealed, and hides it again', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    const q = await createQuestion(lc, {}, { prompt: PROMPT });
    await playQuestion(lc, q);
    await answer(s, q, { options: [opt(q, 'A')] });
    await reveal(lc, q); // revealed while still open
    await later(lc, DAY);
    await nothing(s);
    await close(lc, q);
    await reveal(lc, q, false);
    await nothing(s);
    expect((await review(s, q.items[0]?.id ?? '', [opt(q, 'B')])).status).toBe(404);
    await reveal(lc, q);
    expect((await book(s)).total).toBe(1);
  });

  it('never shows an exam that is running or unrevealed, nor one that needs Safe Exam Browser', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    /** `seb`: requires Safe Exam Browser, with this student exempted so that they can sit it at all. */
    const sit = async (seb: boolean) => {
      const q = await createQuestion(lc, { kind: 'exam', title: 'Midterm' }, { prompt: PROMPT, points: 1 });
      if (seb) {
        const put = (path: string, body: object) => call('PUT', `/activities/${q.id}/seb/${path}`, { body, headers: lc.staffHeaders });
        const r = await put('settings', { mode: 'required' });
        if (r.status !== 200) throw new Error(await r.text());
        const e = await put(`exempt/${s.id}`, { exempt: true });
        if (e.status !== 200) throw new Error(`exempt ${await e.text()}`);
      }
      await playQuestion(lc, q);
      await get(s, `/activities/${q.id}`);
      const handedIn = await call('POST', `/activities/${q.id}/submission`, {
        body: { answers: [{ item_id: q.items[0]?.id, answer: { options: [opt(q, 'A')] } }] },
        headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
      });
      if (handedIn.status !== 200) throw new Error(`hand in ${await handedIn.text()}`);
      return q;
    };
    const plain = await sit(false);
    await later(lc, DAY);
    await nothing(s);
    await close(lc, plain);
    await nothing(s);
    await reveal(lc, plain);
    expect((await book(s)).total).toBe(1);
    await d1.prepare(`UPDATE activities SET deleted_at = 1 WHERE id = ?`).bind(plain.id).run();

    const locked = await sit(true);
    await close(lc, locked);
    await reveal(lc, locked);
    await later(lc, DAY);
    await nothing(s);
    expect((await review(s, locked.items[0]?.id ?? '', [opt(locked, 'B')])).status).toBe(404);
  });

  it('leaves out anonymous answers, hidden history, other students and people outside the course', async () => {
    const lc = await liveCourse(2);
    const [s, other] = lc.students as [TestUser, TestUser];
    const anon = await missed(lc, { anonymous: true });
    await reveal(lc, anon);
    await later(lc, DAY);
    await nothing(s);

    const q = await createQuestion(lc, {}, { prompt: PROMPT });
    await playQuestion(lc, q);
    await answer(s, q, { options: [opt(q, 'A')] });
    await close(lc, q);
    await reveal(lc, q);
    await later(lc, DAY);
    expect((await queue(s)).due_count).toBe(1);
    await nothing(other);
    expect((await review(other, q.items[0]?.id ?? '', [opt(q, 'B')])).status).toBe(404);
    await nothing(lc.teacher);

    const history = (on: number) => d1.prepare(`UPDATE courses SET student_history_enabled = ? WHERE id = ?`).bind(on, lc.cid).run();
    await history(0);
    await nothing(s);
    await history(1);
    await d1
      .prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`)
      .bind(lc.cid, s.id)
      .run();
    await nothing(s);
  });

  it('hands out a session with look-alike concepts taking turns', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    for (const tag of ['正比關係', '正比關係', '反比關係', '反比關係']) await reveal(lc, await missed(lc, { tags: [tag], title: tag }));
    await later(lc, DAY);
    const { items } = await get<{ items: { activity_title: string }[] }>(s, '/me/review/queue');
    expect(items.map((i) => i.activity_title)).toEqual(['正比關係', '反比關係', '正比關係', '反比關係']);
  });

  it('rejects options of another question and two picks on a single choice', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    const q = await missed(lc);
    await reveal(lc, q);
    await later(lc, DAY);
    const item = q.items[0]?.id ?? '';
    expect((await review(s, item, [crypto.randomUUID()])).status).toBe(400);
    expect((await review(s, item, [opt(q, 'A'), opt(q, 'B')])).status).toBe(400);
    expect((await queue(s)).due_count).toBe(1);
  });

  it('lists the class hotspots to staff, without saying who', async () => {
    const lc = await liveCourse(6);
    await missed(
      lc,
      {},
      {
        options: [
          { label: 'A', misconception: '質量＝重量' },
          { label: 'B', is_correct: true },
        ],
      },
    );
    const res = await call('GET', `/courses/${lc.cid}/review-hotspots`, { headers: lc.staffHeaders });
    const body = await res.json<{ items: unknown[] }>();
    expect(body.items).toMatchObject([{ answered: 6, wrong: 6, misconceptions: [{ label: '質量＝重量', picks: 6 }] }]);
    for (const s of lc.students) expect(JSON.stringify(body)).not.toContain(s.id);
  });
});

describe('study reminder', () => {
  const hourNow = () => new Date(now() + 8 * 3_600_000).getUTCHours();
  const set = async (s: TestUser, body: Record<string, unknown>) => call('PUT', '/me/study-reminder', { body, headers: await bearer(s) });
  const device = (s: TestUser) =>
    d1
      .prepare(`INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, 'ios', 1, 1)`)
      .bind(crypto.randomUUID(), s.id)
      .run();
  const run = async () => {
    const q = fakeQueue();
    const report = await studyRemindersJob(testEnv({ FCM_SERVICE_ACCOUNT: '{}', UNICOU_PUSH_QUEUE: q.queue }));
    return { report, sent: pushItems(q.sent) };
  };

  it('is off until turned on, goes out at the chosen hour only, once a day, and can be switched off', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    const q = await missed(lc);
    await reveal(lc, q);
    await device(s);
    await later(lc, 2 * DAY);

    expect(await get(s, '/me/study-reminder')).toEqual({ enabled: false, hour: 19 });
    expect((await run()).sent).toEqual([]);
    expect(await (await set(s, { hour: (hourNow() + 1) % 24, enabled: true })).json()).toMatchObject({ enabled: true });
    expect((await run()).sent).toEqual([]);
    await set(s, { hour: hourNow() });
    const first = await run();
    expect(first.sent).toMatchObject([{ event: 'study', user_id: s.id, count: 1 }]);
    expect(pushContent(first.sent[0] as DeliverItem)).toMatchObject({ data: { route: '/study', type: 'study' } });
    expect(JSON.stringify(first.sent)).not.toContain(PROMPT);
    // Same day: nothing more, even if the hour is changed and changed back.
    expect((await run()).sent).toEqual([]);
    await later(lc, DAY);
    expect((await run()).sent).toHaveLength(1);

    // PATCH /me (the existing notification preferences) switches it off too, and keeps the other switches.
    const me = await call('PATCH', '/me', { body: { notify_prefs: { study_reminder: false } }, headers: await bearer(s) });
    expect((await me.json<{ notify_prefs: Record<string, boolean> }>()).notify_prefs).toMatchObject({
      announcement: true,
      study_reminder: false,
    });
    await later(lc, DAY);
    expect((await run()).sent).toEqual([]);
  });

  it('sends nothing when nothing is due', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    await device(s);
    await set(s, { enabled: true, hour: hourNow() });
    expect((await run()).report).toMatchObject({ candidates: 1, sent: 0 });
  });
});
