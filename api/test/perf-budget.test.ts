/**
 * Statements each request of an App start and of a check-in sends to Postgres. Through Hyperdrive every statement counts toward the
 * daily query allowance (free plan: 100,000 a day, BEGIN and COMMIT included), so these are pinned: a change that sends more fails
 * here and has to raise the number on purpose. The numbers are printed too (`statements …`), for the load estimate in the docs.
 */
import { describe, expect, it } from 'vitest';
import { setQueryProbe } from '../src/db';
import { call } from './helpers/app';
import { bearer } from './helpers/fixtures';
import { answer, checkIn, createQuestion, liveCourse, opt, openSheet, playQuestion } from './helpers/live';

interface Count {
  status: number;
  statements: number;
  writes: number;
}

async function counted(name: string, send: () => Promise<Response>): Promise<Count> {
  const sent: string[] = [];
  setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
  try {
    const res = await send();
    await res.arrayBuffer();
    const writes = sent.filter((q) => /^\s*(insert|update|delete)\b/i.test(q)).length;
    console.log(`statements ${name}: ${sent.length} (${writes} writes)`);
    return { status: res.status, statements: sent.length, writes };
  } finally {
    setQueryProbe(undefined);
  }
}

const QUIET = 500;

/**
 * Lets the background work of the requests before (waitUntil: notices, nudges) end, so that it is not counted with the next one:
 * until nothing was sent for QUIET ms. A fixed wait was too short on a busy machine.
 */
async function settled(): Promise<void> {
  let last = Date.now();
  const giveUp = last + 20 * QUIET;
  setQueryProbe({ query: () => undefined, batch: () => undefined, sent: () => (last = Date.now()) });
  try {
    while (Date.now() - last < QUIET && Date.now() < giveUp) await new Promise((r) => setTimeout(r, 50));
  } finally {
    setQueryProbe(undefined);
  }
}

describe('statements per request', () => {
  it('Home with an exam open: its window and its title come in the same statement', async () => {
    const lc = await liveCourse(1);
    const [student = lc.teacher] = lc.students;
    const exam = await createQuestion(lc, { kind: 'exam' }, { points: 1 });
    await playQuestion(lc, exam);
    await settled(); // the nudge to Home, as below
    const headers = await bearer(student);
    const n = await counted('GET /me/home (an open exam)', () => call('GET', '/me/home', { headers }));
    expect.soft([n.status, n.statements]).toEqual([200, 1]);
    const { live } = await (await call('GET', '/me/home', { headers })).json<{ live: { id: string }[] }>();
    expect(live.map((l) => l.id)).toEqual([exam.id]);
  });

  it('an App start as a student, opening a course and checking in stay within their budget', async () => {
    const lc = await liveCourse(2);
    const [student = lc.teacher] = lc.students;
    const headers = await bearer(student);
    const sheet = await openSheet(lc);
    // CourseLive tells the students' home pages 250 ms later (HOME_NUDGE_DELAY_MS, waitUntil): a statement of its own, which
    // on a slow machine fell into the count of whichever request was running.
    await settled();
    const runs: [string, () => Promise<Response>, number][] = [
      ['GET /status', () => call('GET', '/status'), 4],
      // What needs only the signed-in user rides the sign-in check (middleware/auth.ts signedInWith).
      ['GET /me', () => call('GET', '/me', { headers }), 1],
      ['GET /me/home', () => call('GET', '/me/home', { headers }), 1],
      ['GET /me/timetable?friends=1', () => call('GET', '/me/timetable?friends=1', { headers }), 1],
      ['POST /me/live/ticket', () => call('POST', '/me/live/ticket', { headers }), 1],
      ['GET /courses/{cid}?open=true', () => call('GET', `/courses/${lc.cid}?open=true`, { headers }), 3],
      ['GET /courses/{cid}?open=true (again)', () => call('GET', `/courses/${lc.cid}?open=true`, { headers }), 2],
      // The live tab's exams ride the same statement (a request of their own before).
      [
        'GET /courses/{cid}?open=true&exams_since= (again)',
        () => call('GET', `/courses/${lc.cid}?open=true&exams_since=0`, { headers }),
        2,
      ],
      ['POST /courses/{cid}/live/ticket', () => call('POST', `/courses/${lc.cid}/live/ticket`, { headers }), 1],
      ['GET /courses/{cid}/live', () => call('GET', `/courses/${lc.cid}/live`, { headers }), 1],
      // The sheet and the course membership come with the sign-in check (middleware/firstRead.ts).
      ['POST /attendance/{id}/check-in', () => checkIn(lc, student, sheet.id), 1],
    ];
    for (const [name, send, budget] of runs) {
      const n = await counted(name, send);
      expect.soft({ name, status: n.status }).toEqual({ name, status: 200 });
      expect.soft({ name, statements: Math.min(n.statements, budget) }).toEqual({ name, statements: n.statements });
    }
    // Opened after the loop, for the budgets above. One statement: sign-in, SEB settings (sebGate)
    // and course membership.
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    // Background work of opening it (waitUntil) must be over before the answer's statements are counted.
    await settled();
    const n = await counted('POST /activities/{id}/responses', () => answer(student, q, { options: [opt(q, 'B')] }));
    expect.soft(n.status).toBe(200);
    expect.soft(n.statements).toBe(1);
    const read = await counted('GET /activities/{id}', () => call('GET', `/activities/${q.id}`, { headers }));
    expect.soft(read).toMatchObject({ status: 200, statements: 1 });
  });

  it('announcements: the first reader of a revision pays for the bodies, the rest of the class one statement', async () => {
    const lc = await liveCourse(2);
    const [first = lc.teacher, second = lc.teacher] = lc.students;
    const list = `/courses/${lc.cid}/announcements`;
    const { id } = await (await call('POST', list, { body: { title: 'A', body: 'B' }, headers: lc.staffHeaders })).json<{ id: string }>();
    const get = async (path: string, user: { id: string }) => {
      const headers = await bearer(user);
      return (await counted(`GET ${path === list ? 'announcements' : 'announcement'}`, () => call('GET', path, { headers }))).statements;
    };
    expect([await get(list, first), await get(list, second), await get(list, first)]).toEqual([2, 1, 1]);
    expect([await get(`/announcements/${id}`, first), await get(`/announcements/${id}`, second)]).toEqual([1, 1]); // the same key
  });

  it('the grade table, the assignment list and an exam cost the same however much the course holds', async () => {
    const lc = await liveCourse(3);
    const [student = lc.teacher] = lc.students;
    const mine = await bearer(student);
    const hw = { title: 'A', status: 'published', max_score: 10 };
    for (let i = 0; i < 3; i++)
      expect((await call('POST', `/courses/${lc.cid}/assignments`, { body: hw, headers: lc.staffHeaders })).status).toBe(201);
    const made = await call('POST', `/courses/${lc.cid}/activities`, {
      headers: lc.staffHeaders,
      body: {
        kind: 'exam',
        title: 'E',
        duration_sec: 3600,
        exam: { monitor: true },
        items: [{ type: 'single', prompt: 'q', points: 1, options: [{ label: 'A', is_correct: true }, { label: 'B' }] }],
      },
    });
    expect(made.status).toBe(201);
    const { id } = await made.json<{ id: string }>();
    expect((await call('POST', `/activities/${id}/open`, { headers: lc.staffHeaders })).status).toBe(200);
    // Its background work (waitUntil) must be over before the reads are counted.
    await settled();
    const app = { 'X-UniCou-App': 'web/9.9.9' };
    const runs: [string, () => Promise<Response>, number][] = [
      // Sign-in with the course role, the page of students and everything about them ride one statement.
      ['GET grades', () => call('GET', `/courses/${lc.cid}/grades`, { headers: lc.staffHeaders }), 1],
      // Everything rides the sign-in check.
      ['GET assignments (staff)', () => call('GET', `/courses/${lc.cid}/assignments`, { headers: lc.staffHeaders }), 1],
      ['GET assignments (student)', () => call('GET', `/courses/${lc.cid}/assignments`, { headers: mine }), 1],
      // The activity and the student's own window ride the sign-in check too (middleware/sebGate.ts).
      ['GET exam (student)', () => call('GET', `/activities/${id}`, { headers: { ...mine, ...app } }), 1],
      ['GET exam monitor', () => call('GET', `/activities/${id}/monitor`, { headers: lc.staffHeaders }), 2],
      // The list, the student's own windows and the titles without their question ride the sign-in check.
      ['GET activities (student)', () => call('GET', `/courses/${lc.cid}/activities`, { headers: mine }), 1],
      ['GET activities (staff)', () => call('GET', `/courses/${lc.cid}/activities`, { headers: lc.staffHeaders }), 1],
      ['GET exam windows', () => call('GET', `/activities/${id}/windows`, { headers: lc.staffHeaders }), 1],
      ['GET folders', () => call('GET', `/courses/${lc.cid}/folders`, { headers: mine }), 1],
      ['GET members', () => call('GET', `/courses/${lc.cid}/members`, { headers: lc.staffHeaders }), 1],
      ['GET groups', () => call('GET', `/courses/${lc.cid}/groups`, { headers: lc.staffHeaders }), 1],
    ];
    for (const [name, send, budget] of runs) {
      const n = await counted(name, send);
      expect.soft({ name, status: n.status, statements: n.statements }).toEqual({ name, status: 200, statements: budget });
    }
  });

  it("a question's staff panels: one statement each, and the live answers one more for the names", async () => {
    const lc = await liveCourse(2);
    const [student = lc.teacher] = lc.students;
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    expect((await answer(student, q, { options: [opt(q, 'B')] })).status).toBe(200);
    await settled();
    const get = (path: string) => counted(`GET ${path}`, () => call('GET', `/activities/${q.id}/${path}`, { headers: lc.staffHeaders }));
    expect.soft(await get('learning')).toMatchObject({ status: 200, statements: 1 });
    expect.soft(await get('reasons')).toMatchObject({ status: 200, statements: 1 });
    expect.soft(await get('responses')).toMatchObject({ status: 200, statements: 2 });
  });

  it('a create with an Idempotency-Key costs two statements more than without, a replay only the claim and the read', async () => {
    const lc = await liveCourse(0);
    const url = `/courses/${lc.cid}/assignments`;
    await settled();
    const plain = await counted('POST assignment', () => call('POST', url, { body: { title: 'A' }, headers: lc.staffHeaders }));
    const key = { ...lc.staffHeaders, 'Idempotency-Key': crypto.randomUUID() };
    await settled(); // the notice of A reads the course's members
    const first = await counted('POST assignment + key', () => call('POST', url, { body: { title: 'B' }, headers: key }));
    await settled();
    const replay = await counted('POST assignment + key (replay)', () => call('POST', url, { body: { title: 'B' }, headers: key }));
    expect(first.statements).toBe(plain.statements + 2);
    expect(replay.status).toBe(201);
    // auth with the course role, claim (conflict), stored row
    expect(replay.statements).toBeLessThanOrEqual(3);
  });
});
