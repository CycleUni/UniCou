import { d1 } from '../pg';
/**
 * v1.1 activities (M5-B05): question sets (T-QST-11, D-20), review data (T-LIVE-11), single-activity
 * export (T-LIVE-12), reset with run_no (T-LIVE-13), students viewing the key (S-LIVE-09).
 */
import { env } from 'cloudflare:workers';
import { runDurableObjectAlarm, runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { processExport } from '../../src/services/exports/exports';
import { rawLiveStub } from '../../src/services/live/liveClient';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  advance,
  answer,
  clock,
  connect,
  createQuestion,
  drainAlarms,
  evictDurableObject,
  liveCourse,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';

const SET_ITEMS = [
  {
    type: 'single',
    prompt: 'Capital of Taiwan?',
    options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }],
  },
  {
    type: 'multi',
    prompt: 'Even numbers',
    options: [{ label: '2', is_correct: true }, { label: '3' }, { label: '4', is_correct: true }],
  },
  { type: 'text', prompt: 'Comments?' },
];

async function createSet(lc: LiveCourse, over: Record<string, unknown> = {}): Promise<Question> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'set', title: 'Survey', items: SET_ITEMS, ...over },
    headers: lc.staffHeaders,
  });
  if (res.status !== 201) throw new Error(`createSet ${res.status} ${await res.text()}`);
  return res.json();
}

function opt(q: Question, item: number, option: number): string {
  return q.items[item]?.options[option]?.id ?? '';
}

async function submit(student: TestUser, q: Question, answers: unknown[], key = crypto.randomUUID()) {
  return call('POST', `/activities/${q.id}/submission`, {
    body: { answers },
    headers: { ...(await bearer(student)), 'Idempotency-Key': key },
  });
}

/** Everything right for the set above. */
const allRight = (q: Question) => [
  { item_id: q.items[0]?.id, answer: { options: [opt(q, 0, 0)] } },
  { item_id: q.items[1]?.id, answer: { options: [opt(q, 1, 0), opt(q, 1, 2)] } },
  { item_id: q.items[2]?.id, answer: { text: 'nice' } },
];

async function closeAndSettle(lc: LiveCourse, q: { id: string }) {
  const res = await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
  if (res.status !== 200) throw new Error(`close ${res.status}`);
  await drainAlarms(lc.stub);
  const row = await d1.prepare(`SELECT status FROM activities WHERE id = ?`).bind(q.id).first<{ status: string }>();
  if (row?.status !== 'closed') throw new Error(`not settled: ${row?.status}`);
}

describe('question sets (T-QST-11, D-20)', () => {
  it('creates a mixed set; question still needs exactly one item', async () => {
    const lc = await liveCourse(0);
    const q = await createSet(lc);
    expect(q).toMatchObject({ kind: 'set', status: 'ready' });
    expect(q.items.map((i) => i.type)).toEqual(['single', 'multi', 'text']);
    const two = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { items: [SET_ITEMS[2], SET_ITEMS[2]] },
      headers: lc.staffHeaders,
    });
    expect(await two.json()).toMatchObject({ error: { fields: { items: 'activities.validation.questionNeedsOneItem' } } });
    const none = await call('POST', `/courses/${lc.cid}/activities`, { body: { kind: 'set', items: [] }, headers: lc.staffHeaders });
    expect(await none.json()).toMatchObject({ error: { fields: { items: 'activities.validation.itemsRequired' } } });
    const list = await (
      await call('GET', `/courses/${lc.cid}/activities`, { headers: lc.staffHeaders })
    ).json<{ results: { id: string; item_count: number; kind: string }[] }>();
    expect(list.results.find((r) => r.id === q.id)).toMatchObject({ kind: 'set', item_count: 3 });
    // A question cannot grow to two items through PUT either.
    const one = await createQuestion(lc);
    const put = await call('PUT', `/activities/${one.id}`, {
      body: { rev: 0, items: [SET_ITEMS[2], SET_ITEMS[2]] },
      headers: lc.staffHeaders,
    });
    expect(await errCode(put)).toBe('common.errValidation');
    const dup = await (await call('POST', `/activities/${q.id}/duplicate`, { headers: lc.staffHeaders })).json<Question>();
    expect(dup).toMatchObject({ kind: 'set' });
    expect(dup.items).toHaveLength(3);
  });

  it('whole-set submission: atomic validation, single submit, idempotent replay, correctness per item', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await createSet(lc);
    await playQuestion(lc, q);

    // /responses is for question/quick; sets go through /submission.
    expect(await errCode(await answer(s1, q, { options: [opt(q, 0, 0)] }))).toBe('live.errKindMismatch');

    // One bad answer rejects the whole submission (nothing written).
    const bad = await submit(s1, q, [
      { item_id: q.items[0]?.id, answer: { options: [opt(q, 0, 0)] } },
      { item_id: q.items[1]?.id, answer: { options: [opt(q, 0, 1)] } },
    ]);
    expect(bad.status).toBe(400);
    expect(await bad.json()).toMatchObject({
      error: { code: 'live.errInvalidAnswer', fields: { 'answers.1.answer.options': 'live.validation.invalidAnswer' } },
    });
    const dupItems = await submit(s1, q, [
      { item_id: q.items[0]?.id, answer: { options: [opt(q, 0, 0)] } },
      { item_id: q.items[0]?.id, answer: { options: [opt(q, 0, 1)] } },
    ]);
    expect(await dupItems.json()).toMatchObject({ error: { fields: { answers: 'live.validation.duplicateItem' } } });
    expect((await submit(s1, q, [])).status).toBe(400);
    expect(
      (await call('POST', `/activities/${q.id}/submission`, { body: { answers: allRight(q) }, headers: await bearer(s1) })).status,
    ).toBe(400); // Idempotency-Key required

    const key = crypto.randomUUID();
    const ok = await submit(s1, q, allRight(q), key);
    expect(ok.status).toBe(200);
    const body = await ok.json<{ submission_id: string; rev: number; answers: { item_id: string; rev: number }[] }>();
    expect(body).toMatchObject({ rev: 1, revise_allowed: false });
    expect(body.answers.map((a) => a.rev)).toEqual([1, 1, 1]);
    const replay = await submit(s1, q, allRight(q), key);
    expect(replay.headers.get('Idempotent-Replayed')).toBe('true');
    expect(await replay.json()).toMatchObject({ submission_id: body.submission_id, rev: 1 });
    expect(await errCode(await submit(s1, q, allRight(q)))).toBe('live.errAlreadyAnswered');

    // Partial submission is fine (non-graded set): s2 answers one item, wrongly.
    expect((await submit(s2, q, [{ item_id: q.items[0]?.id, answer: { options: [opt(q, 0, 1)] } }])).status).toBe(200);

    const mine = await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s1) })
    ).json<{ source: string; results: unknown[] }>();
    expect(mine.source).toBe('live');
    expect(mine.results).toHaveLength(3);

    const stats = await (
      await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders })
    ).json<{ stats: { answered_count: number; items: { correct_count: number | null; answered_count: number }[] } }>();
    expect(stats.stats.answered_count).toBe(2);
    expect(stats.stats.items.map((i) => [i.answered_count, i.correct_count])).toEqual([
      [2, 1],
      [1, 1],
      [1, null],
    ]);
  });

  it('allow_revise lets a student resubmit; changed items bump rev, omitted items stay', async () => {
    const lc = await liveCourse(1);
    const s1 = lc.students[0] ?? lc.teacher;
    const q = await createSet(lc, { allow_revise: true });
    await playQuestion(lc, q);
    expect((await submit(s1, q, allRight(q))).status).toBe(200);
    const again = await (
      await submit(s1, q, [{ item_id: q.items[2]?.id, answer: { text: 'changed' } }])
    ).json<{ rev: number; answers: { rev: number }[] }>();
    expect(again).toMatchObject({ rev: 2, answers: [{ rev: 2 }] });
    await closeAndSettle(lc, q);
    const rows = await d1
      .prepare(`SELECT item_id, rev, answer_json FROM responses WHERE activity_id = ? ORDER BY rev, item_id`)
      .bind(q.id)
      .all<{ rev: number; answer_json: string }>();
    expect(rows.results.map((r) => r.rev).sort()).toEqual([1, 1, 2]);
    const sub = await d1.prepare(`SELECT rev, status FROM submissions WHERE activity_id = ?`).bind(q.id).first();
    expect(sub).toMatchObject({ rev: 2, status: 'submitted' });
  });

  it('a set does not end with the class session (SDD §10.3.2); submissions after close are refused', async () => {
    const lc = await liveCourse(1);
    const s1 = lc.students[0] ?? lc.teacher;
    const q = await createSet(lc);
    const quick = await createQuestion(lc);
    await playQuestion(lc, q);
    await playQuestion(lc, quick);
    const end = await (
      await call('POST', `/courses/${lc.cid}/class-sessions/current/end`, { headers: lc.staffHeaders })
    ).json<{
      closed: string[];
    }>();
    expect(end.closed).toEqual([quick.id]);
    expect((await submit(s1, q, allRight(q))).status).toBe(200);
    await closeAndSettle(lc, q);
    expect(await errCode(await submit(s1, q, allRight(q)))).toBe('live.errClosed');
  });

  it('settles every item × student across DO restarts after each alarm (flush path)', async () => {
    const lc = await liveCourse(4);
    const q = await createSet(lc);
    await playQuestion(lc, q);
    for (const s of lc.students) expect((await submit(s, q, allRight(q))).status).toBe(200);
    const evict = async () => {
      try {
        await evictDurableObject(rawLiveStub(env, lc.cid));
      } catch {
        // not running
      }
    };
    await evict();
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    for (let i = 0; i < 40; i++) {
      await evict();
      const stub = rawLiveStub(env, lc.cid);
      const at = await runInDurableObject(stub, (_i, state) => state.storage.getAlarm());
      if (at === null) break;
      if (at > clock() + 60 * 60_000) break; // only the purge remains
      if (at > clock()) advance(at - clock());
      await runDurableObjectAlarm(stub);
    }
    const row = await d1
      .prepare(`SELECT status, response_count, submission_count FROM activities WHERE id = ?`)
      .bind(q.id)
      .first<{ status: string; response_count: number; submission_count: number }>();
    expect(row).toEqual({ status: 'closed', response_count: 12, submission_count: 4 });
  });
});

describe('review data (T-LIVE-11)', () => {
  it('is 409 until settled, then summarises from D1 with the correct-count distribution', async () => {
    const lc = await liveCourse(3);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const q = await createSet(lc);
    expect(await errCode(await call('GET', `/activities/${q.id}/review`, { headers: lc.staffHeaders }))).toBe('live.errNotClosed');
    await playQuestion(lc, q);
    expect(await errCode(await call('GET', `/activities/${q.id}/review`, { headers: lc.staffHeaders }))).toBe('live.errStillOpen');
    await submit(s1, q, allRight(q));
    await submit(s2, q, [
      { item_id: q.items[0]?.id, answer: { options: [opt(q, 0, 0)] } },
      { item_id: q.items[1]?.id, answer: { options: [opt(q, 1, 1)] } },
    ]);
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    expect(await errCode(await call('GET', `/activities/${q.id}/review`, { headers: lc.staffHeaders }))).toBe('live.errSettling');
    await drainAlarms(lc.stub);
    const res = await call('GET', `/activities/${q.id}/review`, { headers: lc.staffHeaders });
    expect(res.status).toBe(200);
    const r = await res.json<{
      run_no: number;
      keyed_item_count: number;
      respondent_count: number;
      roster_count: number;
      score_distribution: { correct: number; count: number }[];
      stats: { items: { correct_count: number | null }[] };
      students: { user_id: string; answered: boolean; answered_items: number; correct_items: number | null; seat_no: number }[];
      activity: { items: { options: { is_correct?: boolean }[] }[] };
    }>();
    expect(r).toMatchObject({ run_no: 1, keyed_item_count: 2, respondent_count: 2, roster_count: 3 });
    expect(r.score_distribution).toEqual([
      { correct: 0, count: 0 },
      { correct: 1, count: 1 },
      { correct: 2, count: 1 },
    ]);
    expect(r.stats.items.map((i) => i.correct_count)).toEqual([2, 1, null]);
    expect(r.students.map((s) => [s.seat_no, s.answered, s.answered_items, s.correct_items])).toEqual([
      [1, true, 3, 2],
      [2, true, 2, 1],
      [3, false, 0, 0],
    ]);
    expect(r.activity.items[0]?.options.some((o) => o.is_correct === true)).toBe(true);
    // Students have no review endpoint.
    expect((await call('GET', `/activities/${q.id}/review`, { headers: await bearer(s1) })).status).toBe(403);
  });

  it('anonymous activities never list students (D-05)', async () => {
    const lc = await liveCourse(1);
    const q = await createSet(lc, { anonymous: true });
    await playQuestion(lc, q);
    await submit(lc.students[0] ?? lc.teacher, q, allRight(q));
    await closeAndSettle(lc, q);
    const r = await (await call('GET', `/activities/${q.id}/review`, { headers: lc.staffHeaders })).json<Record<string, unknown>>();
    expect(r.students).toBeNull();
    expect(JSON.stringify(r)).not.toContain(lc.students[0]?.id ?? 'x');
  });
});

describe('single-activity export (T-LIVE-12)', () => {
  it('409 while live, 202 after settle; the job writes one row per answer', async () => {
    const lc = await liveCourse(1);
    const q = await createSet(lc);
    await playQuestion(lc, q);
    await submit(lc.students[0] ?? lc.teacher, q, allRight(q));
    expect(await errCode(await call('POST', `/activities/${q.id}/export`, { headers: lc.staffHeaders }))).toBe('live.errSettling');
    await closeAndSettle(lc, q);
    const res = await call('POST', `/activities/${q.id}/export`, {
      body: { format: 'csv' },
      headers: lc.staffHeaders,
      env: testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue }),
    });
    expect(res.status).toBe(202);
    const job = await res.json<{ id: string; kind: string; params: { activity_id: string } }>();
    expect(job).toMatchObject({ kind: 'activity_result', params: { activity_id: q.id } });
    expect(await processExport(env, job.id, 1)).toBe('done');
    const done = await d1.prepare(`SELECT status, row_count FROM export_jobs WHERE id = ?`).bind(job.id).first();
    expect(done).toMatchObject({ status: 'done', row_count: 4 }); // header + 3 answers
    const bad = await call('POST', `/activities/${q.id}/export`, { body: { format: 'pdf' }, headers: lc.staffHeaders });
    expect(bad.status).toBe(400);
  });
});

describe('reset records (T-LIVE-13)', () => {
  it('never while ready or open; asked while settling, it lands behind the verify and students answer again', async () => {
    const lc = await liveCourse(1);
    const s1 = lc.students[0] ?? lc.teacher;
    const q = await createQuestion(lc);
    const b = opt(q, 0, 1);
    expect(await errCode(await call('POST', `/activities/${q.id}/reset`, { headers: lc.staffHeaders }))).toBe('live.errNotClosed');
    await playQuestion(lc, q);
    expect(await errCode(await call('POST', `/activities/${q.id}/reset`, { headers: lc.staffHeaders }))).toBe('live.errStillOpen');
    expect((await answer(s1, q, { options: [b] })).status).toBe(200);
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    const statsRev = async () =>
      (await d1.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(lc.cid).first<{ stats_rev: number }>())?.stats_rev ?? 0;
    const before = await statsRev();
    const { socket } = await connect(lc, s1);
    socket?.send('hello', { last_seq: 0 });
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    // Settling no longer refuses the reset: the intent is recorded and answered at once, and the
    // response still shows the settling run until the reset lands behind the verify.
    const res = await call('POST', `/activities/${q.id}/reset`, { headers: lc.staffHeaders });
    expect(res.status).toBe(200);
    const pending = await res.json<{ id: string; status: string; run_no: number; revealed: boolean }>();
    expect(pending).toMatchObject({ id: q.id, run_no: 1, revealed: true });
    expect(['closing', 'flushing']).toContain(pending.status);
    await drainAlarms(lc.stub);
    const settled = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<Record<string, unknown>>();
    expect(settled).toMatchObject({ id: q.id, status: 'ready', run_no: 2, revealed: false, opened_at: null, closed_at: null });
    // One bump for the settle verify, one for the reset taking the closed run out of the statistics.
    expect(await statsRev()).toBe(before + 2);
    const ev = await socket?.next('activity.reset');
    expect(ev?.data).toEqual({ activity_id: q.id, run_no: 2 });
    socket?.ws.close();
    // The closed local copy is gone from the DO; audit written.
    const units = await runInDurableObject(lc.stub, (_i, state) =>
      state.storage.sql.exec<{ n: number }>(`SELECT COUNT(*) AS n FROM live_units WHERE unit_id = ?`, q.id).one(),
    );
    expect(units.n).toBe(0);
    const audit = await d1
      .prepare(`SELECT details_json FROM audit_events WHERE action = 'activity.reset' AND target_id = ?`)
      .bind(q.id)
      .first<{ details_json: string }>();
    expect(JSON.parse(audit?.details_json ?? '{}')).toEqual({ from_run_no: 1, run_no: 2, pending_settle: true });

    // Items of a reset activity are frozen (run 1 responses reference them); title still editable.
    const cur = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ rev: number }>();
    const put = await call('PUT', `/activities/${q.id}`, { body: { rev: cur.rev, items: [SET_ITEMS[2]] }, headers: lc.staffHeaders });
    expect(await errCode(put)).toBe('live.errNotEditable');

    // Run 2: the same student answers again; run 1 stays readable via review?run_no=1.
    await playQuestion(lc, q);
    expect((await answer(s1, q, { options: [opt(q, 0, 0)] })).status).toBe(200);
    await closeAndSettle(lc, q);
    const runs = await d1
      .prepare(`SELECT run_no, is_correct FROM responses WHERE activity_id = ? ORDER BY run_no`)
      .bind(q.id)
      .all<{ run_no: number; is_correct: number }>();
    expect(runs.results).toEqual([
      { run_no: 1, is_correct: 1 },
      { run_no: 2, is_correct: 0 },
    ]);
    const r1 = await (
      await call('GET', `/activities/${q.id}/review?run_no=1`, { headers: lc.staffHeaders })
    ).json<{ run_no: number; current_run_no: number; score_distribution: { count: number }[] }>();
    expect(r1).toMatchObject({ run_no: 1, current_run_no: 2, score_distribution: [{ count: 0 }, { count: 1 }] });
    expect((await call('GET', `/activities/${q.id}/review?run_no=3`, { headers: lc.staffHeaders })).status).toBe(404);
    // Current-run reads only see run 2.
    const list = await (
      await call('GET', `/activities/${q.id}/responses`, { headers: lc.staffHeaders })
    ).json<{ results: { is_correct: boolean }[] }>();
    expect(list.results).toEqual([expect.objectContaining({ is_correct: false })]);
  });

  it('an anonymous activity stays anonymous after a reset (D-05)', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc, { anonymous: true });
    await playQuestion(lc, q);
    await closeAndSettle(lc, q);
    await call('POST', `/activities/${q.id}/reset`, { headers: lc.staffHeaders });
    const cur = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<{ rev: number }>();
    const put = await call('PUT', `/activities/${q.id}`, { body: { rev: cur.rev, anonymous: false }, headers: lc.staffHeaders });
    expect(await errCode(put)).toBe('live.errNotEditable');
  });
});

describe('students view the key after reveal (S-LIVE-09)', () => {
  it('history shows the key and own correctness only once revealed', async () => {
    const lc = await liveCourse(1);
    const s1 = lc.students[0] ?? lc.teacher;
    const sh = await bearer(s1);
    const q = await createSet(lc);
    await playQuestion(lc, q);
    await submit(s1, q, allRight(q));
    await closeAndSettle(lc, q);
    const hidden = await (await call('GET', `/activities/${q.id}`, { headers: sh })).json<{ items: { options: object[] }[] }>();
    expect(hidden.items.flatMap((i) => i.options).every((o) => !('is_correct' in o))).toBe(true);
    const mineHidden = await (await call('GET', `/activities/${q.id}/my-response`, { headers: sh })).json<{ results: object[] }>();
    expect(mineHidden.results.every((r) => !('is_correct' in r))).toBe(true);
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    const shown = await (
      await call('GET', `/activities/${q.id}`, { headers: sh })
    ).json<{ items: { options: { is_correct?: boolean }[] }[] }>();
    expect(shown.items[0]?.options.map((o) => o.is_correct)).toEqual([true, false]);
    const mine = await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: sh })
    ).json<{ results: { item_id: string; is_correct?: boolean | null }[] }>();
    expect(Object.fromEntries(mine.results.map((r) => [r.item_id, r.is_correct]))).toEqual({
      [q.items[0]?.id ?? '']: true,
      [q.items[1]?.id ?? '']: true,
      [q.items[2]?.id ?? '']: null,
    });
    const list = await (await call('GET', `/courses/${lc.cid}/activities`, { headers: sh })).json<{ results: { id: string }[] }>();
    expect(list.results.map((r) => r.id)).toContain(q.id);
  });
});
