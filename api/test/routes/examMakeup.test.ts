import { d1 } from '../pg';
/**
 * T-EXAM-14 restricted make-up reopen (SDD §22.32.10 first batch): a make-up opens a closed exam again for its students only.
 * Other students' manual grades, the run number, the class-period columns and the class's notifications are left alone.
 * Control case: the existing openActivity reopen (push, rewritten times, manual grades kept).
 */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it, onTestFinished } from 'vitest';
import { scheduledActivityPlay } from '../../src/jobs/scheduledActivities';
import { POLICY } from '../../src/lib/policy';
import { call, errCode, fakeQueue, pushItems, testEnv } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  advance,
  clock,
  drainAlarms,
  failD1,
  healD1,
  liveCourse,
  playQuestion,
  unitPhase,
  type LiveCourse,
  type Question,
} from '../helpers/live';

interface ExamItem {
  id: string;
  type: string;
  options: { id: string; label: string }[];
}
interface Exam {
  id: string;
  rev: number;
  items: ExamItem[];
}

const ITEMS = [
  { type: 'single', prompt: 'Capital?', points: 2, options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }] },
  { type: 'text', prompt: 'Explain.', points: 3 },
  { type: 'text', prompt: 'Say yes.', points: 1, correct_text: 'yes' },
];
const FCM = '{"client_email":"x","private_key":"y"}';

async function createExam(lc: LiveCourse, over: Record<string, unknown> = {}): Promise<Exam> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Final', items: ITEMS, duration_sec: 600, ...over },
    headers: lc.staffHeaders,
  });
  if (res.status !== 201) throw new Error(`createExam ${res.status} ${await res.text()}`);
  return res.json();
}

const opt = (q: Exam, label: string) => q.items[0]?.options.find((o) => o.label === label)?.id ?? '';
const item = (q: Exam, i: number) => q.items[i]?.id ?? '';

async function handIn(s: TestUser, q: Exam, answers: unknown[]) {
  return call('POST', `/activities/${q.id}/submission`, {
    body: { answers },
    headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
  });
}

async function settle(lc: LiveCourse, q: { id: string }, body?: unknown) {
  const res = await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders, ...(body ? { body } : {}) });
  expect(res.status).toBe(200);
  await drainAlarms(lc.stub);
}

const d1Activity = (id: string) =>
  d1
    .prepare(
      `SELECT status, run_no, opened_at, ends_at, closed_at, close_reason, general_ended_at, first_revealed_at, makeup_base_json FROM activities WHERE id = ?`,
    )
    .bind(id)
    .first<Record<string, number | string | null>>();

const responseOf = (aid: string, uid: string, iid: string) =>
  d1
    .prepare(
      `SELECT id, score, is_correct, graded_by, graded_at, grade_rev, rev FROM responses WHERE activity_id = ? AND user_id = ? AND item_id = ?`,
    )
    .bind(aid, uid, iid)
    .first<Record<string, number | string | null>>();

const subOf = (aid: string, uid: string) =>
  d1
    .prepare(`SELECT status, auto_score, manual_score, total_score FROM submissions WHERE activity_id = ? AND respondent_key = ?`)
    .bind(aid, `u:${uid}`)
    .first<Record<string, number | string | null>>();

/** DO events of a type for an audience (what a connected student would have been sent). */
const doEvents = (lc: LiveCourse, type: string) =>
  runInDurableObject(lc.stub, (_i, state) =>
    state.storage.sql
      .exec<{ audience: string; data_json: string }>(`SELECT audience, data_json FROM events WHERE type = ?`, type)
      .toArray(),
  );

/**
 * A: answers everything, text graded by hand; B: never opened the paper; C: answered. The exam settles, A's text gets a
 * manual grade. Returns the exam and A's graded response.
 */
async function gradedExam(lc: LiveCourse) {
  const [a = lc.teacher, , c = lc.teacher] = lc.students;
  const q = await createExam(lc);
  await playQuestion(lc, q as unknown as Question);
  expect(
    (
      await handIn(a, q, [
        { item_id: item(q, 0), answer: { options: [opt(q, 'Taipei')] } },
        { item_id: item(q, 1), answer: { text: 'essay' } },
        { item_id: item(q, 2), answer: { text: 'Yes' } },
      ])
    ).status,
  ).toBe(200);
  await handIn(c, q, [{ item_id: item(q, 0), answer: { options: [opt(q, 'Tainan')] } }]);
  await settle(lc, q);
  const text = await responseOf(q.id, a.id, item(q, 1));
  const g = await call('PATCH', `/responses/${String(text?.id)}/grade`, { body: { score: 2.5, rev: 0 }, headers: lc.staffHeaders });
  expect(g.status).toBe(200);
  return q;
}

async function setMakeup(lc: LiveCourse, q: Exam, s: TestUser, startIn = 60_000, lengthMs = 600_000) {
  const starts = clock() + startIn;
  const res = await call('PUT', `/activities/${q.id}/windows/${s.id}`, {
    body: { makeup_starts_at: starts, makeup_ends_at: starts + lengthMs, reason: 'leave' },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(200);
  return res.json<{ rev: number; state: string }>();
}

describe('restricted make-up reopen (SDD §22.32.10 #1, #4)', () => {
  it('B writes in a make-up; A’s grades, the run, the class columns and the class notifications are untouched', async () => {
    const lc = await liveCourse(3);
    const [a = lc.teacher, b = lc.teacher, c = lc.teacher] = lc.students;
    const q = await gradedExam(lc);
    const before = await d1Activity(q.id);
    const aText = await responseOf(q.id, a.id, item(q, 1));
    const aKey = await responseOf(q.id, a.id, item(q, 2));
    const aSub = await subOf(q.id, a.id);
    expect(aSub).toMatchObject({ status: 'graded', manual_score: 2.5 });
    expect(aKey).toMatchObject({ is_correct: 1, score: 1 }); // T-EXAM-07 key mark

    await setMakeup(lc, q, b);
    advance(61_000);
    // The per-minute cron opens it (no push: the queue is watched with FCM configured).
    const q2 = fakeQueue();
    const pushEnv = testEnv({ UNICOU_PUSH_QUEUE: q2.queue, FCM_SERVICE_ACCOUNT: FCM });
    await scheduledActivityPlay(pushEnv);
    const during = await d1Activity(q.id);
    expect(during).toMatchObject({ status: 'open', run_no: before?.run_no, opened_at: before?.opened_at, ends_at: before?.ends_at });
    expect(during?.closed_at).toBe(before?.closed_at);
    expect(during?.makeup_base_json).not.toBeNull();
    expect(pushItems(q2.sent).filter((m) => (m as { event?: string }).event === 'activity')).toEqual([]);
    // Q9: one push, to B only.
    const makeupPushes = pushItems(q2.sent).filter((m) => (m as { event?: string }).event === 'makeup') as {
      kind: string;
      user_id: string;
    }[];
    expect(makeupPushes.map((m) => [m.kind, m.user_id])).toEqual([['deliver', b.id]]);
    // The class does not see it on home or as open in the list; their own papers still read from D1.
    const home = await (await call('GET', '/me/home', { headers: await bearer(c) })).json<{ live: { id: string }[] }>();
    expect(home.live.map((l) => l.id)).not.toContain(q.id);
    const list = await (
      await call('GET', `/courses/${lc.cid}/activities`, { headers: await bearer(c) })
    ).json<{
      results: { id: string; status: string }[];
    }>();
    expect(list.results.find((x) => x.id === q.id)).toMatchObject({ status: 'closed', results_pending: true });
    const cMine = await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(c) })
    ).json<{
      results: unknown[];
      submission: { status: string } | null;
    }>();
    expect(cMine.results).toHaveLength(1);
    expect(cMine.submission).toMatchObject({ status: 'graded' });
    const bHome = await (await call('GET', '/me/home', { headers: await bearer(b) })).json<{ live: { id: string }[] }>();
    expect(bHome.live.map((l) => l.id)).toContain(q.id);

    // C is a regular student: closed for them, and they never got `activity.opened`.
    const cView = await call('GET', `/activities/${q.id}`, { headers: await bearer(c) });
    expect(await cView.json()).toMatchObject({ status: 'closed', results_pending: true, my_window: { state: 'ended' } });
    expect(
      await doEvents(lc, 'activity.opened').then(
        (e) => e.filter((x) => (JSON.parse(x.data_json) as { activity_id?: string }).activity_id === q.id).length,
      ),
    ).toBe(1);

    // B writes the make-up.
    const bView = await call('GET', `/activities/${q.id}`, { headers: await bearer(b) });
    expect(await bView.json()).toMatchObject({ status: 'open', my_window: { state: 'makeup' } });
    expect(
      (
        await handIn(b, q, [
          { item_id: item(q, 0), answer: { options: [opt(q, 'Taipei')] } },
          { item_id: item(q, 2), answer: { text: 'no' } },
        ])
      ).status,
    ).toBe(200);
    advance(600_000);
    await drainAlarms(lc.stub);
    expect(await unitPhase(lc.stub, q.id)).toBe('closed');

    const after = await d1Activity(q.id);
    expect(after).toMatchObject({
      status: 'closed',
      run_no: before?.run_no,
      opened_at: before?.opened_at,
      ends_at: before?.ends_at,
      closed_at: before?.closed_at,
      close_reason: before?.close_reason,
      makeup_base_json: null,
    });
    expect(await responseOf(q.id, a.id, item(q, 1))).toEqual(aText);
    expect(await responseOf(q.id, a.id, item(q, 2))).toEqual(aKey);
    expect(await subOf(q.id, a.id)).toEqual(aSub);
    // B's answers reached D1 and were scored automatically.
    expect(await subOf(q.id, b.id)).toMatchObject({ status: 'graded', auto_score: 2, total_score: 2 });
    expect(await responseOf(q.id, b.id, item(q, 2))).toMatchObject({ is_correct: 0, score: 0 });
  });

  it('an answer of the make-up the database lost is noticed before the exam counts as closed; the class keeps its grades', async () => {
    const lc = await liveCourse(3);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await gradedExam(lc);
    const graded = [await responseOf(q.id, a.id, item(q, 1)), await subOf(q.id, a.id)];
    await setMakeup(lc, q, b);
    advance(61_000);
    await scheduledActivityPlay(testEnv());
    expect((await handIn(b, q, [{ item_id: item(q, 0), answer: { options: [opt(q, 'Taipei')] } }])).status).toBe(200);
    // Answers and verify in one batch, as for a small class, could not differ: apart, as for a large one.
    const policy = POLICY as { LIVE_FLUSH_COMBINED_MAX_ROWS: number };
    const cap = policy.LIVE_FLUSH_COMBINED_MAX_ROWS;
    policy.LIVE_FLUSH_COMBINED_MAX_ROWS = 0;
    onTestFinished(() => void (policy.LIVE_FLUSH_COMBINED_MAX_ROWS = cap));
    failD1((_op, sql) => /update "activities" set .*"flushed_at"/i.test(sql));
    advance(600_000);
    await drainAlarms(lc.stub, { max: 6 });
    expect(await responseOf(q.id, b.id, item(q, 0))).toMatchObject({ score: 2 });
    expect((await d1Activity(q.id))?.status).not.toBe('closed');
    await d1.prepare(`DELETE FROM responses WHERE activity_id = ? AND user_id = ?`).bind(q.id, b.id).run();
    healD1();
    await drainAlarms(lc.stub);
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', makeup_base_json: null });
    expect(await responseOf(q.id, b.id, item(q, 0))).toMatchObject({ score: 2, is_correct: 1 });
    expect([await responseOf(q.id, a.id, item(q, 1)), await subOf(q.id, a.id)]).toEqual(graded);
  });

  it('a student opening the paper inside the make-up starts it at once (idempotent with the cron)', async () => {
    const lc = await liveCourse(3);
    const [, b = lc.teacher] = lc.students;
    const q = await gradedExam(lc);
    await setMakeup(lc, q, b);
    advance(61_000);
    const view = await call('GET', `/activities/${q.id}`, { headers: await bearer(b) });
    expect(await view.json()).toMatchObject({ status: 'open', my_window: { state: 'makeup' }, my_submission: { status: 'in_progress' } });
    const report = await scheduledActivityPlay(env);
    expect(report).toMatchObject({ opened: 0 });
    expect((await d1Activity(q.id))?.status).toBe('open');
  });
});

describe('the existing reopen (SDD §22.32.10 #2, control case)', () => {
  it('openActivity pushes to the class, rewrites the times and keeps manual grades', async () => {
    const lc = await liveCourse(3);
    const [a = lc.teacher] = lc.students;
    const q = await gradedExam(lc);
    const before = await d1Activity(q.id);
    const aText = await responseOf(q.id, a.id, item(q, 1));
    advance(5_000);
    const qq = fakeQueue();
    const res = await call('POST', `/activities/${q.id}/open`, {
      body: {},
      headers: lc.staffHeaders,
      env: testEnv({ UNICOU_PUSH_QUEUE: qq.queue, FCM_SERVICE_ACCOUNT: FCM }),
    });
    expect(res.status).toBe(200);
    expect(pushItems(qq.sent).filter((m) => (m as { event?: string }).event === 'activity').length).toBe(1);
    const during = await d1Activity(q.id);
    expect(during?.run_no).toBe(before?.run_no);
    expect(during?.opened_at).not.toBe(before?.opened_at);
    expect(during?.closed_at).toBeNull();
    await settle(lc, q, { force: true });
    const text = await responseOf(q.id, a.id, item(q, 1));
    expect(text).toMatchObject({ score: aText?.score, graded_by: aText?.graded_by, grade_rev: aText?.grade_rev });
  });
});

describe('during a make-up (SDD §22.32.10 #3)', () => {
  it('others get the closed view and time-up; grading, patchLive, reset and edits are refused', async () => {
    const lc = await liveCourse(3);
    const [a = lc.teacher, b = lc.teacher, c = lc.teacher] = lc.students;
    const q = await gradedExam(lc);
    await setMakeup(lc, q, b);
    advance(61_000);
    await scheduledActivityPlay(env);
    expect((await d1Activity(q.id))?.status).toBe('open');

    expect(await (await call('GET', `/activities/${q.id}`, { headers: await bearer(c) })).json()).toMatchObject({ status: 'closed' });
    expect(await errCode(await handIn(c, q, [{ item_id: item(q, 0), answer: { options: [opt(q, 'Taipei')] } }]))).toBe('live.errTimeUp');

    const text = await responseOf(q.id, a.id, item(q, 1));
    const grade = await call('PATCH', `/responses/${String(text?.id)}/grade`, { body: { score: 1, rev: 1 }, headers: lc.staffHeaders });
    expect(grade.status).toBe(409);
    expect(await errCode(await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders }))).toBe(
      'exam.errMakeupOpen',
    );
    expect(await errCode(await call('POST', `/activities/${q.id}/reset`, { body: {}, headers: lc.staffHeaders }))).toBe(
      'exam.errMakeupOpen',
    );
    const fresh = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ rev: number }>();
    expect(
      await errCode(await call('PUT', `/activities/${q.id}`, { body: { rev: fresh.rev, allow_revise: true }, headers: lc.staffHeaders })),
    ).toBe('exam.errMakeupOpen');
    const key = await call('PUT', `/activities/${q.id}/items/${item(q, 2)}/correct-text`, {
      body: { correct_text: 'no', rev: fresh.rev },
      headers: lc.staffHeaders,
    });
    expect(key.status).toBe(409);
  });
});

describe('extensions (T-EXAM-14)', () => {
  it('ended by the teacher for the class only: the class still has a moment to send its papers', async () => {
    const lc = await liveCourse(3);
    const [a = lc.teacher, b = lc.teacher, late = lc.teacher] = lc.students;
    const q = await createExam(lc);
    await call('PUT', `/activities/${q.id}/windows/${b.id}`, {
      body: { extra_sec: 300, reason: 'accommodation' },
      headers: lc.staffHeaders,
    });
    await playQuestion(lc, q as unknown as Question);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    advance(3000);
    expect((await handIn(a, q, [{ item_id: item(q, 0), answer: { options: [opt(q, 'Taipei')] } }])).status).toBe(200);
    advance(3000);
    expect(await errCode(await handIn(late, q, []))).toBe('live.errTimeUp');
  });

  it('the class ends, an extended student keeps writing to their own deadline; reveal waits', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await createExam(lc);
    const put = await call('PUT', `/activities/${q.id}/windows/${b.id}`, {
      body: { extra_sec: 300, reason: 'accommodation' },
      headers: lc.staffHeaders,
    });
    expect(put.status).toBe(200);
    await playQuestion(lc, q as unknown as Question);
    await call('GET', `/activities/${q.id}`, { headers: await bearer(b) });
    advance(600_000 + 6_000); // past the class deadline + grace
    await drainAlarms(lc.stub, { until: clock() });
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    expect(await (await call('GET', `/activities/${q.id}`, { headers: await bearer(a) })).json()).toMatchObject({
      status: 'closed',
      results_pending: true,
    });
    expect(await errCode(await handIn(a, q, []))).toBe('live.errTimeUp');
    const bView = await (await call('GET', `/activities/${q.id}`, { headers: await bearer(b) })).json<{ my_ends_at: number }>();
    expect(bView).toMatchObject({ status: 'open', my_window: { state: 'extended' } });
    expect((await handIn(b, q, [{ item_id: item(q, 0), answer: { options: [opt(q, 'Taipei')] } }])).status).toBe(200);
    await drainAlarms(lc.stub);
    expect((await d1Activity(q.id))?.status).toBe('closed');
    expect((await d1Activity(q.id))?.general_ended_at).not.toBeNull();
    expect(await subOf(q.id, b.id)).toMatchObject({ auto_score: 2 });
  });

  it('reveal is refused while a make-up is pending; after a reveal no window may be added', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await createExam(lc);
    await playQuestion(lc, q as unknown as Question);
    await settle(lc, q);
    await setMakeup(lc, q, b, 3_600_000);
    const rev = await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    expect(rev.status).toBe(409);
    expect(await rev.json()).toMatchObject({ error: { code: 'exam.errWindowsPending', user_ids: [b.id] } });
    expect((await call('DELETE', `/activities/${q.id}/windows/${b.id}`, { headers: lc.staffHeaders })).status).toBe(204);
    expect((await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders })).status).toBe(200);
    expect((await d1Activity(q.id))?.first_revealed_at).not.toBeNull();
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: false }, headers: lc.staffHeaders });
    const again = await call('PUT', `/activities/${q.id}/windows/${a.id}`, {
      body: { makeup_starts_at: clock() + 60_000, makeup_ends_at: clock() + 120_000, reason: 'leave' },
      headers: lc.staffHeaders,
    });
    expect(await errCode(again)).toBe('exam.errEverRevealed');
  });

  it('no more time for a paper already handed in, and none for a class that is over; a make-up still is possible', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await createExam(lc);
    await playQuestion(lc, q as unknown as Question);
    expect((await handIn(a, q, [{ item_id: item(q, 0), answer: { options: [opt(q, 'Tainan')] } }])).status).toBe(200);
    const put = (s: TestUser, body: Record<string, unknown>) =>
      call('PUT', `/activities/${q.id}/windows/${s.id}`, { body: { ...body, reason: 'leave' }, headers: lc.staffHeaders });
    const makeup = () => ({ makeup_starts_at: clock() + 60_000, makeup_ends_at: clock() + 600_000 });
    const refused = async (res: Response) => [res.status, res.ok ? null : await errCode(res)];
    expect(await refused(await put(a, { extra_sec: 300 }))).toEqual([409, 'exam.errAlreadySubmitted']);
    await settle(lc, q);
    expect(await refused(await put(a, makeup()))).toEqual([409, 'exam.errAlreadySubmitted']);
    expect(await refused(await put(b, { extra_sec: 300 }))).toEqual([409, 'exam.errWindowExpired']);
    const windows = await d1.prepare(`SELECT COUNT(*) AS n FROM exam_windows WHERE activity_id = ?`).bind(q.id).first<{ n: number }>();
    expect(windows?.n).toBe(0);
    expect((await put(b, makeup())).status).toBe(200);
  });

  it('validates windows and keeps them to staff', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await createExam(lc, { duration_sec: null });
    const put = (body: unknown, h = lc.staffHeaders) => call('PUT', `/activities/${q.id}/windows/${s.id}`, { body, headers: h });
    const field = async (body: unknown) => (await (await put(body)).json<{ error: { fields?: Record<string, string> } }>()).error.fields;
    expect(await field({ reason: 'leave' })).toMatchObject({ window: 'exam.validation.windowEmpty' });
    expect(await field({ extra_sec: 60, multiplier_pct: 150, reason: 'leave' })).toMatchObject({ window: 'exam.validation.windowExtra' });
    expect(await field({ multiplier_pct: 150, reason: 'leave' })).toMatchObject({ multiplier_pct: 'exam.validation.windowMultiplier' });
    expect(await field({ makeup_starts_at: clock() + 10_000, makeup_ends_at: clock(), reason: 'leave' })).toMatchObject({
      makeup_ends_at: 'exam.validation.windowRange',
    });
    expect(await errCode(await put({ extra_sec: 60, reason: 'leave' }, await bearer(s)))).toBe('common.errForbidden');
    const other = await call('PUT', `/activities/${q.id}/windows/${lc.teacher.id}`, {
      body: { extra_sec: 60, reason: 'leave' },
      headers: lc.staffHeaders,
    });
    expect(await errCode(other)).toBe('exam.errNotStudent');
    const ok = await put({ extra_sec: 60, reason: 'accommodation', note: 'private' });
    expect(ok.status).toBe(200);
    const stale = await put({ extra_sec: 90, reason: 'accommodation', rev: 0 });
    expect(await errCode(stale)).toBe('common.errConflict');
    const list = await (await call('GET', `/activities/${q.id}/windows`, { headers: lc.staffHeaders })).json<{ results: unknown[] }>();
    expect(list.results).toHaveLength(1);
    expect(list.results[0]).toMatchObject({ user_id: s.id, extra_sec: 60, note: 'private', reason: 'accommodation' });
  });

  it('sets one window for many students at once, replacing the ones they have', async () => {
    const lc = await liveCourse(3);
    const q = await createExam(lc);
    const ids = lc.students.map((s) => s.id);
    const bulk = (user_ids: string[], extra_sec: number) =>
      call('POST', `/activities/${q.id}/windows:bulk`, {
        body: { user_ids, extra_sec, reason: 'accommodation' },
        headers: lc.staffHeaders,
      });
    expect((await bulk(ids.slice(0, 1), 60)).status).toBe(200);
    expect((await bulk(ids, 90)).status).toBe(200);
    expect((await bulk([ids[0] ?? '', ids[0] ?? ''], 30)).status).toBe(400);
    const list = await (
      await call('GET', `/activities/${q.id}/windows`, { headers: lc.staffHeaders })
    ).json<{ results: { user_id: string; extra_sec: number; rev: number }[] }>();
    expect(list.results.map((r) => [r.user_id, r.extra_sec, r.rev]).sort()).toEqual(ids.map((id, i) => [id, 90, i === 0 ? 2 : 1]).sort());
  });
});
