import { d1 } from '../pg';
/**
 * Exam time from each student's own start (`exam.timing = 'personal'`, SDD §22.94): the server end to end. The numbers in the
 * names are the rules of the design (docs/superpowers/specs/2026-12-25-exam-rules-design.md, "Rules added after the design review").
 */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { scheduledActivityPlay } from '../../src/jobs/scheduledActivities';
import { examSessionScope } from '../../src/services/seb/examSession';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  advance,
  clock,
  connect,
  drainAlarms,
  evictDurableObject,
  hello,
  liveCourse,
  playQuestion,
  unitPhase,
  type LiveCourse,
  type Question,
} from '../helpers/live';

const MIN = 60_000;
const HOUR = 60 * MIN;
const GRACE = POLICY.LIVE_SUBMIT_GRACE_MS;
/** A held draft is taken in the first moment its student's own hand-in is refused. */
const COLLECT = GRACE + 1;
const ITEMS = [
  { type: 'single', prompt: 'Capital?', points: 2, options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }] },
  { type: 'text', prompt: 'Explain.', points: 3 },
];

type Json = Record<string, unknown>;
const json = async (r: Response, status = 200): Promise<Json> => {
  expect(r.status, await r.clone().text()).toBe(status);
  return r.json();
};
const get = async (path: string, s: TestUser) => json(await call('GET', path, { headers: await bearer(s) }));

async function create(lc: LiveCourse, exam: Json = {}, over: Json = {}): Promise<Question> {
  lc.staffHeaders = await bearer(lc.teacher);
  const body = { kind: 'exam', title: 'Midterm', items: ITEMS, duration_sec: 1800, exam: { timing: 'personal', ...exam }, ...over };
  return (await json(await call('POST', `/courses/${lc.cid}/activities`, { body, headers: lc.staffHeaders }), 201)) as unknown as Question;
}
async function played(lc: LiveCourse, exam: Json = {}, over: Json = {}): Promise<Question> {
  const q = await create(lc, exam, over);
  await playQuestion(lc, q);
  return q;
}
const item = (q: Question, i: number) => q.items[i]?.id ?? '';
const opt = (q: Question, label: string) => q.items[0]?.options.find((o) => o.label === label)?.id ?? '';
const essay = (q: Question, text: string) => ({ item_id: item(q, 1), answer: { text } });
const choice = (q: Question, label = 'Taipei') => ({ item_id: item(q, 0), answer: { options: [opt(q, label)] } });
const start = (q: Question, s: TestUser) => get(`/activities/${q.id}`, s);
const save = async (q: Question, s: TestUser, answers: unknown[], seq = 1) =>
  call('PUT', `/activities/${q.id}/draft`, { body: { seq, answers }, headers: await bearer(s) });
const send = async (q: Question, s: TestUser, body: Json) =>
  call('POST', `/activities/${q.id}/submission`, { body, headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() } });
const staff = async (lc: LiveCourse, method: string, path: string, body?: Json) =>
  call(method, path, { ...(body === undefined ? {} : { body }), headers: await bearer(lc.teacher) });
const listed = async (lc: LiveCourse, q: Question, s: TestUser) =>
  ((await get(`/courses/${lc.cid}/activities?kind=exam`, s)).results as Json[]).find((r) => r.id === q.id);
const rows = (lc: LiveCourse, sql: string, ...args: unknown[]) =>
  runInDurableObject(lc.stub, (_i, state) => state.storage.sql.exec(sql, ...args).toArray()) as Promise<Json[]>;
const drafts = (lc: LiveCourse, q: Question) => rows(lc, `SELECT user_id FROM live_exam_drafts WHERE activity_id = ?`, q.id);
const paperRow = async (lc: LiveCourse, q: Question, s: TestUser) =>
  (
    await rows(lc, `SELECT status, submitted_at, from_draft, rev FROM live_submissions WHERE activity_id = ? AND user_id = ?`, q.id, s.id)
  )[0];
const dueAt = async (lc: LiveCourse, q: Question) => (await rows(lc, `SELECT v FROM meta WHERE k = ?`, `exam_due:${q.id}`))[0]?.v ?? null;

describe('a deadline of their own', () => {
  it('home shows the student’s own deadline, and the exam only while they can write', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await played(lc);
    await start(q, s);
    const mine = clock() + 30 * MIN;
    const live = async () => ((await get('/me/home', s)).live as Json[]).find((x) => x.id === q.id);
    expect(await live()).toMatchObject({ ends_at: mine });
    advance(30 * MIN + GRACE + 1);
    expect(await live()).toBeUndefined();
  });

  it('starts with the paper, not with the entry page; reading again or a restarted object never starts it anew', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await create(lc);
    expect(await playQuestion(lc, q)).toMatchObject({ ends_at: null });
    expect(await get(`/activities/${q.id}/exam-entry`, a)).toMatchObject({
      state: 'ready',
      timing: 'personal',
      duration_sec: 1800,
      latest_end_at: null,
      ends_at: null,
    });
    advance(10 * MIN);
    const mine = clock() + 30 * MIN;
    expect(await start(q, a)).toMatchObject({ my_ends_at: mine, ends_at: null, exam: { timing: 'personal' } });
    advance(5 * MIN);
    await evictDurableObject(lc.stub);
    expect(await start(q, a)).toMatchObject({ my_ends_at: mine });
    expect(await get(`/activities/${q.id}/exam-entry`, a)).toMatchObject({ state: 'started', ends_at: mine });
    expect(await listed(lc, q, a)).toMatchObject({ status: 'open', my_ends_at: mine });
    expect(await listed(lc, q, b)).toMatchObject({ status: 'open', my_ends_at: null });
    expect(await start(q, b)).toMatchObject({ my_ends_at: clock() + 30 * MIN });
  });

  it('refuses drafts and hand-ins of a student whose time is over while others go on', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await played(lc);
    await start(q, a);
    advance(20 * MIN);
    await start(q, b);
    advance(10 * MIN + GRACE + 1);
    expect(await errCode(await save(q, a, [essay(q, 'late')]))).toBe('live.errTimeUp');
    expect(await errCode(await send(q, a, { answers: [essay(q, 'late')] }))).toBe('live.errTimeUp');
    expect((await send(q, b, { answers: [essay(q, 'in time')] })).status).toBe(200);
    expect(await start(q, a)).toMatchObject({ status: 'closed', ended_reason: 'time_up', my_submission: { status: 'in_progress' } });
  });
});

describe('the class end', () => {
  it('1: a scheduled close is the class end, the earlier of the two, and leaves the length alone', async () => {
    const lc = await liveCourse(1);
    const open_at = clock() + HOUR;
    const [none, later, sooner] = [
      await create(lc),
      await create(lc, { latest_end_at: open_at + 5 * HOUR }),
      await create(lc, { latest_end_at: open_at + HOUR }),
    ];
    const close_at = open_at + 2 * HOUR;
    for (const q of [none, later, sooner])
      expect((await staff(lc, 'PUT', `/activities/${q.id}/schedule`, { open_at, close_at })).status).toBe(200);
    advance(HOUR + 1000);
    await scheduledActivityPlay(env);
    for (const [q, end] of [
      [none, close_at],
      [later, close_at],
      [sooner, open_at + HOUR],
    ] as const)
      expect(await json(await staff(lc, 'GET', `/activities/${q.id}`))).toMatchObject({
        status: 'open',
        ends_at: end,
        duration_sec: 1800,
        exam: { timing: 'personal', latest_end_at: end },
      });
  });

  it('must lie ahead when the exam opens or is scheduled, belongs to personal time only, and is not copied', async () => {
    const lc = await liveCourse(1);
    const wrong = { error: { fields: { latest_end_at: 'exam.validation.latestEndAt' } } };
    const q = await create(lc, { latest_end_at: clock() + HOUR });
    expect(await json(await staff(lc, 'PUT', `/activities/${q.id}/schedule`, { open_at: clock() + 2 * HOUR }), 400)).toMatchObject(wrong);
    const copy = await json(await staff(lc, 'POST', `/activities/${q.id}/duplicate`), 201);
    expect(copy).toMatchObject({ exam: { timing: 'personal', latest_end_at: null } });
    advance(HOUR);
    expect(await json(await staff(lc, 'POST', `/activities/${q.id}/open`, {}), 400)).toMatchObject(wrong);
    const body = { kind: 'exam', title: 'x', items: ITEMS, exam: { timing: 'class', latest_end_at: clock() + HOUR } };
    expect((await staff(lc, 'POST', `/courses/${lc.cid}/activities`, body)).status).toBe(400);
  });

  it('gives a late starter what is left, lets nobody start after it, and then closes the exam', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const end = clock() + 40 * MIN;
    const q = await played(lc, { latest_end_at: end });
    expect(await get(`/activities/${q.id}/exam-entry`, a)).toMatchObject({ latest_end_at: end, duration_sec: 1800 });
    advance(35 * MIN);
    expect(await start(q, a)).toMatchObject({ my_ends_at: end });
    advance(5 * MIN + 1);
    const over = await start(q, b);
    expect(over).toMatchObject({ status: 'closed', my_submission: null, items: [] });
    await drainAlarms(lc.stub);
    expect(await d1.prepare(`SELECT status, close_reason FROM activities WHERE id = ?`).bind(q.id).first()).toMatchObject({
      status: 'closed',
      close_reason: 'timer',
    });
  });

  it('6: ending the exam gives nothing back to a student whose own time was over', async () => {
    const lc = await liveCourse(2);
    const [early = lc.teacher, writing = lc.teacher] = lc.students;
    const q = await played(lc);
    await start(q, early);
    advance(25 * MIN);
    await start(q, writing);
    advance(5 * MIN + GRACE + 1000);
    expect((await staff(lc, 'POST', `/activities/${q.id}/close`)).status).toBe(200);
    advance(1000);
    expect(await errCode(await send(q, early, { answers: [essay(q, 'again')] }))).toBe('live.errTimeUp');
    expect((await send(q, writing, { answers: [essay(q, 'on its way')] })).status).toBe(200);
  });

  it('6: after it an extension runs to the earlier of their own length and the end plus their extra', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const end = clock() + 60 * MIN;
    const q = await create(lc, { latest_end_at: end });
    for (const s of [a, b])
      await json(await staff(lc, 'PUT', `/activities/${q.id}/windows/${s.id}`, { extra_sec: 600, reason: 'accommodation' }));
    await playQuestion(lc, q);
    advance(25 * MIN);
    expect(await start(q, a)).toMatchObject({ my_ends_at: end + 5 * MIN });
    advance(20 * MIN);
    expect(await start(q, b)).toMatchObject({ my_ends_at: end + 10 * MIN });
    advance(15 * MIN);
    await drainAlarms(lc.stub, { until: clock() });
    advance(MIN);
    expect(await start(q, a)).toMatchObject({ status: 'open', my_ends_at: end + 5 * MIN, my_window: { state: 'extended' } });
    expect(await start(q, b)).toMatchObject({ status: 'open', my_ends_at: end + 10 * MIN });
  });

  it('tells each student their own length and latest end, extension and added time included', async () => {
    const lc = await liveCourse(2);
    const [plain = lc.teacher, longer = lc.teacher] = lc.students;
    const end = clock() + 60 * MIN;
    const q = await create(lc, { latest_end_at: end });
    await json(await staff(lc, 'PUT', `/activities/${q.id}/windows/${longer.id}`, { extra_sec: 600, reason: 'accommodation' }));
    await playQuestion(lc, q);
    const state = async (s: TestUser) =>
      ((await get(`/courses/${lc.cid}/live`, s)).activities as Json[]).find((x) => x.activity_id === q.id);
    const theirs = { duration_sec: 2400, latest_end_at: end + 10 * MIN };
    expect(await get(`/activities/${q.id}/exam-entry`, plain)).toMatchObject({ duration_sec: 1800, latest_end_at: end });
    expect(await get(`/activities/${q.id}/exam-entry`, longer)).toMatchObject(theirs);
    expect(await state(plain)).toMatchObject({ timing: 'personal', duration_sec: 1800, latest_end_at: end });
    expect(await state(longer)).toMatchObject({ timing: 'personal', ...theirs });
    const socket = (await connect(lc, longer)).socket;
    await hello(socket);
    await json(await staff(lc, 'PATCH', `/activities/${q.id}/live`, { extend_sec: 300 }));
    const more = { duration_sec: 2700, latest_end_at: end + 15 * MIN };
    expect((await socket?.next('activity.updated'))?.data).toMatchObject({ timing: 'personal', ...more });
    socket?.ws.close();
    // The latest end is where they may really write until.
    advance(end + 14 * MIN - clock());
    await drainAlarms(lc.stub, { until: clock() });
    expect(await get(`/activities/${q.id}/exam-entry`, longer)).toMatchObject({ state: 'ready', ...more });
    expect(await start(q, longer)).toMatchObject({ status: 'open', my_ends_at: more.latest_end_at });
    const other = await played(lc, { timing: 'class' });
    expect(await get(`/activities/${other.id}/exam-entry`, plain)).toMatchObject({ timing: 'class', latest_end_at: null });
  });

  it('13: without a length the deadline is the class end plus their extra; without either there is none', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const end = clock() + HOUR;
    const q = await create(lc, { latest_end_at: end }, { duration_sec: null });
    await json(await staff(lc, 'PUT', `/activities/${q.id}/windows/${b.id}`, { extra_sec: 600, reason: 'accommodation' }));
    await playQuestion(lc, q);
    expect(await get(`/activities/${q.id}/exam-entry`, a)).toMatchObject({ duration_sec: null, latest_end_at: end });
    expect(await start(q, a)).toMatchObject({ my_ends_at: end });
    expect(await start(q, b)).toMatchObject({ my_ends_at: end + 10 * MIN });
    const free = await played(lc, {}, { duration_sec: null });
    expect(await start(free, a)).toMatchObject({ status: 'open', my_ends_at: null });
  });

  it('11: reopening drops a class end that has passed, unless the call gives a new one', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await played(lc, { latest_end_at: clock() + 10 * MIN });
    advance(10 * MIN);
    await drainAlarms(lc.stub);
    expect(await playQuestion(lc, q)).toMatchObject({ ends_at: null });
    expect(await start(q, s)).toMatchObject({ status: 'open', exam: { latest_end_at: null } });
    await staff(lc, 'POST', `/activities/${q.id}/close`);
    await drainAlarms(lc.stub);
    const next = clock() + 20 * MIN;
    expect(await playQuestion(lc, q, { latest_end_at: next })).toMatchObject({ ends_at: next });
    // Ended early: the class end is still ahead, so it stays.
    await staff(lc, 'POST', `/activities/${q.id}/close`);
    await drainAlarms(lc.stub);
    expect(await playQuestion(lc, q)).toMatchObject({ ends_at: next });
  });
});

describe('collecting a paper at its own deadline', () => {
  it('2: leaves the draft of a student who still has time alone', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await played(lc);
    await start(q, a);
    await save(q, a, [essay(q, 'mine')]);
    const first = clock() + 30 * MIN + COLLECT;
    advance(10 * MIN);
    await start(q, b);
    await save(q, b, [essay(q, 'still writing')]);
    await drainAlarms(lc.stub, { until: first });
    expect(await paperRow(lc, q, a)).toMatchObject({ status: 'submitted' });
    expect(await paperRow(lc, q, b)).toMatchObject({ status: 'in_progress' });
    expect(await drafts(lc, q)).toEqual([{ user_id: b.id }]);
  });

  it('2, 3: hands in that student’s draft alone, once, and arms the alarm for the next one', async () => {
    const lc = await liveCourse(3);
    const [a = lc.teacher, b = lc.teacher, c = lc.teacher] = lc.students;
    const q = await played(lc);
    await start(q, c); // never saves: must not wake anything
    expect(await dueAt(lc, q)).toBeNull();
    await start(q, a);
    await save(q, a, [choice(q), essay(q, 'mine')]);
    const first = clock() + 30 * MIN + COLLECT;
    advance(10 * MIN);
    await start(q, b);
    await save(q, b, [essay(q, 'still writing')]);
    expect(Number(await dueAt(lc, q))).toBe(first);
    await evictDurableObject(lc.stub);
    await drainAlarms(lc.stub, { until: first });
    expect(await paperRow(lc, q, a)).toMatchObject({ status: 'submitted', from_draft: 1, submitted_at: first });
    expect(await paperRow(lc, q, b)).toMatchObject({ status: 'in_progress' });
    expect(await drafts(lc, q)).toEqual([{ user_id: b.id }]);
    expect(Number(await dueAt(lc, q))).toBe(first + 10 * MIN);
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    expect(await get(`/activities/${q.id}/my-response`, a)).toMatchObject({ submission: { status: 'submitted' } });
    advance(first - clock());
    expect(await start(q, c)).toMatchObject({ my_submission: { status: 'in_progress' }, ended_reason: 'time_up' });
  });

  it('3: a draft with nothing usable goes too, so the alarm does not come back for the same moment', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await played(lc);
    await start(q, s);
    await save(q, s, [essay(q, 'x')]);
    await runInDurableObject(lc.stub, (_i, state) => {
      const gone = JSON.stringify([{ itemId: item(q, 0), answerJson: '{"options":["gone"]}' }]);
      state.storage.sql.exec(`UPDATE live_exam_drafts SET answers_json = ? WHERE activity_id = ?`, gone, q.id);
    });
    const ran = await drainAlarms(lc.stub, { until: clock() + HOUR, max: 20 });
    expect(ran).toBeLessThan(5);
    expect(await drafts(lc, q)).toEqual([]);
    expect(await dueAt(lc, q)).toBeNull();
    expect(await paperRow(lc, q, s)).toMatchObject({ status: 'in_progress' });
  });

  it('4: not before the grace is over, so the page’s own hand-in comes first', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await played(lc);
    await start(q, s);
    await save(q, s, [essay(q, 'draft')]);
    const deadline = clock() + 30 * MIN;
    await drainAlarms(lc.stub, { until: deadline + GRACE });
    advance(deadline + GRACE - clock());
    expect(await drafts(lc, q)).toHaveLength(1);
    const { rev } = await json(await send(q, s, { answers: [essay(q, 'the page itself')] }));
    await drainAlarms(lc.stub, { until: deadline + MIN });
    expect(await paperRow(lc, q, s)).toMatchObject({ rev, from_draft: null });
    expect((await get(`/activities/${q.id}/my-response`, s)).results).toMatchObject([{ answer: { text: 'the page itself' } }]);
  });

  it('4: another device’s late hand-in completes a collected paper, measured from the student’s deadline', async () => {
    for (const [late, code] of [
      [POLICY.EXAM_DRAFT_REPLACE_MS, null],
      [POLICY.EXAM_DRAFT_REPLACE_MS + 1, 'live.errTimeUp'],
    ] as const) {
      const lc = await liveCourse(1);
      const [s = lc.teacher] = lc.students;
      const q = await played(lc);
      await start(q, s);
      await save(q, s, [choice(q), essay(q, 'saved')]);
      const deadline = clock() + 30 * MIN;
      await drainAlarms(lc.stub, { until: deadline + COLLECT });
      const collected = Number((await paperRow(lc, q, s))?.rev);
      advance(deadline + late - clock());
      const res = await send(q, s, { answers: [choice(q, 'Tainan'), essay(q, 'last words')], changed: [item(q, 1)] });
      if (code !== null) {
        expect(await errCode(res)).toBe(code);
        continue;
      }
      expect(await json(res)).toMatchObject({ rev: collected + 1, merged: true });
      const mine = (await get(`/activities/${q.id}/my-response`, s)).results as { item_id: string; answer: Json }[];
      expect(mine.find((r) => r.item_id === item(q, 0))?.answer).toEqual({ options: [opt(q, 'Taipei')] });
      expect(mine.find((r) => r.item_id === item(q, 1))?.answer).toEqual({ text: 'last words' });
      // Once.
      expect((await send(q, s, { answers: [essay(q, 'more')] })).status).toBe(409);
    }
  });

  it('tells no score of a paper that the other device may still change', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await played(lc, { score_on_submit: true });
    await start(q, s);
    await save(q, s, [choice(q, 'Tainan')]);
    const first = await json(await send(q, s, { from_draft: true, answers: [] }));
    expect(first).toMatchObject({ from_draft: true });
    expect(first).not.toHaveProperty('early_score');
    advance(3000);
    const early = await get(`/activities/${q.id}/my-response`, s);
    expect(early).not.toHaveProperty('early_score');
    const wait = early.early_score_wait_ms as number;
    expect(wait).toBe(POLICY.EXAM_DRAFT_REPLACE_MS - 3000 + 1);
    advance(wait);
    const later = await get(`/activities/${q.id}/my-response`, s);
    expect(later).toMatchObject({ early_score: { score: 0, max: 5, pending_items: 0 } });
    expect(later).not.toHaveProperty('early_score_wait_ms');
    expect(await errCode(await send(q, s, { answers: [choice(q)], changed: [item(q, 0)] }))).toBe('live.errAlreadyAnswered');
  });

  it('settles what is left when the exam closes, at the student’s own deadline at the latest', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await played(lc);
    for (const s of [a, b]) {
      await start(q, s);
      await save(q, s, [choice(q)]);
    }
    advance(5 * MIN);
    await staff(lc, 'POST', `/activities/${q.id}/close`);
    await drainAlarms(lc.stub);
    const res = await d1.prepare(`SELECT status, auto_score FROM submissions WHERE activity_id = ?`).bind(q.id).all();
    expect(res.results).toEqual([
      { status: 'graded', auto_score: 2 },
      { status: 'graded', auto_score: 2 },
    ]);
  });
});

describe('make-up', () => {
  it('5: a start before it does not count; a start inside has the length, and the period’s end at most', async () => {
    const lc = await liveCourse(2);
    const [before = lc.teacher, inside = lc.teacher] = lc.students;
    const q = await played(lc);
    await start(q, before);
    advance(5 * MIN);
    await staff(lc, 'POST', `/activities/${q.id}/close`);
    await drainAlarms(lc.stub);
    const from = clock() + HOUR;
    const to = from + 60 * MIN;
    for (const s of [before, inside])
      await json(
        await staff(lc, 'PUT', `/activities/${q.id}/windows/${s.id}`, { makeup_starts_at: from, makeup_ends_at: to, reason: 'leave' }),
      );
    advance(HOUR + 1000);
    expect(await get(`/activities/${q.id}/exam-entry`, inside)).toMatchObject({ state: 'ready', ends_at: null, latest_end_at: to });
    expect(await start(q, before)).toMatchObject({ status: 'open', my_ends_at: to });
    const own = clock() + 30 * MIN;
    expect(await start(q, inside)).toMatchObject({ status: 'open', my_ends_at: own, my_window: { state: 'makeup' } });
    await save(q, inside, [essay(q, 'make-up')]);
    await drainAlarms(lc.stub, { until: own + COLLECT });
    expect(await paperRow(lc, q, inside)).toMatchObject({ status: 'submitted', from_draft: 1 });
    expect(await start(q, before)).toMatchObject({ status: 'open', my_ends_at: to });
  });
});

describe('the cap for a forgotten exam', () => {
  it('7: never closes before the class end plus the largest extra, however far it is', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const end = clock() + 20 * HOUR;
    const q = await played(lc, { latest_end_at: end });
    await json(await staff(lc, 'PUT', `/activities/${q.id}/windows/${s.id}`, { extra_sec: 3600, reason: 'accommodation' }));
    await drainAlarms(lc.stub, { until: end - 1 });
    advance(end - 1 - clock());
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    expect(await listed(lc, q, s)).toMatchObject({ status: 'open' });
    await drainAlarms(lc.stub, { until: end + 30 * MIN });
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    await drainAlarms(lc.stub, { until: end + 2 * HOUR });
    expect(await unitPhase(lc.stub, q.id)).toBe('closed');
  });

  it('7: waits for a running deadline, and closes once nobody writes', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await played(lc, {}, { duration_sec: 3 * 3600 });
    const cap = clock() + POLICY.LIVE_IDLE_CLOSE;
    advance(POLICY.LIVE_IDLE_CLOSE - HOUR);
    await start(q, s);
    const mine = clock() + 3 * HOUR;
    // Whatever moved the cap when the paper was opened, put it back to where it would cut the student off.
    await runInDurableObject(lc.stub, (_i, state) => {
      state.storage.sql.exec(`UPDATE live_units SET hard_close_at = ? WHERE unit_id = ?`, cap, q.id);
    });
    await drainAlarms(lc.stub, { until: mine - 1 });
    advance(mine - 1 - clock());
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    expect((await send(q, s, { answers: [essay(q, 'done')] })).status).toBe(200);
    await drainAlarms(lc.stub, { until: clock() + 2 * POLICY.LIVE_IDLE_CLOSE });
    expect(await unitPhase(lc.stub, q.id)).toBe('closed');
  });
});

describe('who asks the live object', () => {
  it('8: publishing waits for a running deadline', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await played(lc);
    const publish = () => staff(lc, 'PATCH', `/activities/${q.id}/live`, { revealed: true });
    await start(q, a);
    await start(q, b);
    await send(q, b, { answers: [] });
    const mine = clock() + 30 * MIN;
    expect(await json(await publish(), 409)).toMatchObject({
      error: { code: 'exam.errWindowsPending', user_ids: [a.id], latest_end_at: mine },
    });
    await send(q, a, { answers: [] });
    expect((await publish()).status).toBe(200);
  });

  it('8: an extension holds publishing back only while that student writes', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await played(lc);
    for (const s of [a, b])
      await json(await staff(lc, 'PUT', `/activities/${q.id}/windows/${s.id}`, { extra_sec: 600, reason: 'accommodation' }));
    await start(q, a);
    const refused = await staff(lc, 'PATCH', `/activities/${q.id}/live`, { revealed: true });
    expect(await json(refused, 409)).toMatchObject({ error: { code: 'exam.errWindowsPending', user_ids: [a.id] } });
    await json(await send(q, a, { answers: [choice(q)] }));
    // `b` has not started: with no class end that would hold it back for ever.
    await json(await staff(lc, 'PATCH', `/activities/${q.id}/live`, { revealed: true }));
  });

  it('8: an exam-only session lasts as long as the student’s own deadline', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await played(lc);
    const t = clock();
    const waiting = await examSessionScope(env, q.id, s.id, t, t);
    expect(waiting?.until).toBe(t + POLICY.EXAM_SESSION_MAX);
    await start(q, s);
    expect((await examSessionScope(env, q.id, s.id, t, clock()))?.until).toBe(t + 30 * MIN + POLICY.EXAM_SESSION_GRACE);
  });

  it('9: the start reaches the student’s own devices; when their time is over everything sent to them says so', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const q = await played(lc);
    const mineSocket = (await connect(lc, a)).socket;
    const other = (await connect(lc, b)).socket;
    for (const ws of [mineSocket, other]) await hello(ws);
    if (!mineSocket || !other) throw new Error('sockets');
    await start(q, a);
    const mine = clock() + 30 * MIN;
    expect((await mineSocket.next('activity.updated')).data).toMatchObject({ my_ends_at: mine, my_window: { ends_at: mine } });
    expect(other.messages.filter((m) => m.type === 'activity.updated')).toHaveLength(0);
    advance(31 * MIN);
    // Any event of the class: theirs says it is over, the others' does not.
    await staff(lc, 'PATCH', `/activities/${q.id}/live`, { show_names: true });
    expect((await mineSocket.next('activity.updated')).data).toMatchObject({ phase: 'closed', ended_reason: 'time_up', my_ends_at: mine });
    expect((await other.next('activity.updated')).data).toMatchObject({ phase: 'open', my_ends_at: null });
    const snap = (await get(`/courses/${lc.cid}/live`, a)).activities as Json[];
    expect(snap.find((x) => x.activity_id === q.id)).toMatchObject({ phase: 'closed', ended_reason: 'time_up', my_ends_at: mine });
    mineSocket.ws.close();
    other.ws.close();
  });
});

describe('added time', () => {
  it('10: lengthens every paper and the class end, stays out of the exam’s length, and is not inherited', async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const end = clock() + 60 * MIN;
    const q = await played(lc, { latest_end_at: end });
    const opened = clock();
    await start(q, a);
    const add = () => staff(lc, 'PATCH', `/activities/${q.id}/live`, { extend_sec: 300 });
    expect(await json(await add())).toMatchObject({ timing: 'personal', duration_sec: 2100, latest_end_at: end + 5 * MIN });
    expect(await start(q, a)).toMatchObject({ my_ends_at: opened + 35 * MIN });
    expect(await get(`/activities/${q.id}/exam-entry`, b)).toMatchObject({ duration_sec: 2100, latest_end_at: end + 5 * MIN });
    expect(await json(await staff(lc, 'GET', `/activities/${q.id}`))).toMatchObject({ duration_sec: 1800, ends_at: end + 5 * MIN });
    expect(await json(await staff(lc, 'POST', `/activities/${q.id}/duplicate`), 201)).toMatchObject({ duration_sec: 1800 });
    await send(q, a, { answers: [] });
    await staff(lc, 'POST', `/activities/${q.id}/close`);
    await drainAlarms(lc.stub);
    await json(await staff(lc, 'POST', `/activities/${q.id}/reset`));
    const stored = await d1
      .prepare(`SELECT settings_json, duration_sec FROM activities WHERE id = ?`)
      .bind(q.id)
      .first<{ settings_json: string }>();
    const kept = JSON.parse(stored?.settings_json ?? '{}') as Json;
    expect(kept).toMatchObject({ timing: 'personal' });
    expect(kept.added_sec).toBeUndefined();
    expect(kept.latest_end_at ?? null).toBeNull();
  });

  it('10: makes no class end where there is none, announces every addition, and needs a limit to lengthen', async () => {
    const lc = await liveCourse(1);
    const q = await played(lc);
    for (const total of [2100, 2400])
      expect(await json(await staff(lc, 'PATCH', `/activities/${q.id}/live`, { extend_sec: 300 }))).toMatchObject({
        ends_at: null,
        duration_sec: total,
      });
    const told = await d1
      .prepare(`SELECT count(*) AS n FROM notifications WHERE ref_id = ? AND kind = 'exam_time_changed'`)
      .bind(q.id)
      .first<{ n: number }>();
    expect(Number(told?.n)).toBe(2);
    const free = await played(lc, {}, { duration_sec: null });
    expect(await json(await staff(lc, 'PATCH', `/activities/${free.id}/live`, { extend_sec: 300 }), 400)).toMatchObject({
      error: { fields: { extend_sec: 'exam.validation.extendNoLimit' } },
    });
  });

  it('10: does not reopen a collected paper, which counts as handed in for monitoring', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await played(lc, { monitor: true });
    await start(q, s);
    const report = async () =>
      call('POST', `/activities/${q.id}/monitor-events`, {
        body: { device_id: 'd', client: 'web', events: [{ id: crypto.randomUUID(), kind: 'beat', at: 1 }] },
        headers: await bearer(s),
      });
    await save(q, s, [essay(q, 'x')]);
    const mine = clock() + 30 * MIN;
    for (let i = 0; i < 30; i++) {
      expect((await report()).status).toBe(200);
      advance(MIN);
    }
    await drainAlarms(lc.stub, { until: mine + COLLECT });
    await staff(lc, 'PATCH', `/activities/${q.id}/live`, { extend_sec: 1800 });
    advance(20 * MIN);
    expect(await errCode(await send(q, s, { answers: [essay(q, 'y')] }))).toBe('live.errAlreadyAnswered');
    const view = await json(await staff(lc, 'GET', `/activities/${q.id}/monitor?details=1`));
    expect(view).toMatchObject({ timing: 'personal', duration_sec: 3600, latest_end_at: null });
    expect((view.students as Json[])[0]).toMatchObject({ state: 'submitted', data: 'ok', gap_ms: 0, ends_at: mine + 30 * MIN });
  });

  it('monitoring: time after the student’s own deadline is no gap', async () => {
    const lc = await liveCourse(2);
    const [s = lc.teacher] = lc.students;
    const q = await played(lc, { monitor: true });
    await start(q, s);
    const mine = clock() + 30 * MIN;
    for (let i = 0; i < 30; i++) {
      await call('POST', `/activities/${q.id}/monitor-events`, {
        body: { device_id: 'd', client: 'web', events: [{ id: crypto.randomUUID(), kind: 'beat', at: 1 }] },
        headers: await bearer(s),
      });
      advance(MIN);
    }
    advance(HOUR);
    const view = await json(await staff(lc, 'GET', `/activities/${q.id}/monitor`));
    const row = (view.students as Json[]).find((x) => x.user_id === s.id);
    expect(row).toMatchObject({ state: 'in_progress', data: 'ok', gap_ms: 0, ends_at: mine });
  });
});

describe('cost', () => {
  it('40 students: one alarm per deadline, and only papers with a draft are read', async () => {
    const lc = await liveCourse(1);
    const [s = lc.teacher] = lc.students;
    const q = await played(lc);
    await start(q, s);
    const t = clock();
    await runInDurableObject(lc.stub, (_i, state) => {
      for (let i = 0; i < 39; i++)
        state.storage.sql.exec(
          `INSERT INTO live_submissions (activity_id, run_no, respondent_key, id, lseq, user_id, status, started_at, rev)
           VALUES (?, 1, ?, ?, ?, ?, 'in_progress', ?, 1)`,
          q.id,
          `u:x${i}`,
          crypto.randomUUID(),
          100_000 + i,
          `x${i}`,
          t,
        );
    });
    await save(q, s, [essay(q, 'x')]);
    const ran = await drainAlarms(lc.stub, { until: t + 30 * MIN + COLLECT });
    expect(ran).toBeLessThanOrEqual(3);
    expect(await paperRow(lc, q, s)).toMatchObject({ status: 'submitted' });
    expect(await dueAt(lc, q)).toBeNull();
  });
});
