/**
 * Exam integrity, item 1 (SDD §22.28): nothing sent to a student carries an exam's questions before that student has a
 * paper in this run: live frames (now or replayed), the live snapshot, the activity itself and the lists around it. With a
 * paper they get their own items; staff see everything as before.
 */
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { evictDurableObject, runInDurableObject } from 'cloudflare:test';
import { connect, drainAlarms, hello, liveCourse, playQuestion, type LiveCourse, type Question, type TestSocket } from '../helpers/live';

const PROMPT = 'Secret-prompt';
const OPTION = 'Secret-option';
const ITEMS = [
  { type: 'single', prompt: `${PROMPT} 1`, points: 1, options: [{ label: `${OPTION} a`, is_correct: true }, { label: `${OPTION} b` }] },
  { type: 'text', prompt: `${PROMPT} 2`, points: 1 },
];

async function createExam(lc: LiveCourse, over: Record<string, unknown> = {}) {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Quiz', items: ITEMS, ...over },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(201);
  return res.json<Question>();
}

const socketOf = async (lc: LiveCourse, u: TestUser): Promise<TestSocket> => {
  const { socket } = await connect(lc, u);
  if (socket === null) throw new Error('no socket');
  return socket;
};
const get = async (s: TestUser, path: string) => {
  const res = await call('GET', path, { headers: await bearer(s) });
  return { status: res.status, text: await res.text() };
};
const itemsOf = (d: Record<string, unknown>) => (d.items as unknown[] | undefined)?.length;
interface Snapshot {
  activities: { activity_id: string; items: { id: string }[] }[];
}
const snapshot = async (s: TestSocket) => {
  s.send('hello');
  return (await s.next('snapshot')).data as unknown as Snapshot;
};

describe('an exam before the student starts it', () => {
  it('live frames and the snapshot carry no question until the paper is started, then the whole paper; staff see all of it', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const student = await socketOf(lc, s1);
    const staff = await socketOf(lc, lc.teacher);
    for (const s of [student, staff]) await hello(s);
    const q = await createExam(lc);
    await playQuestion(lc, q);

    expect(itemsOf((await student.next('activity.opened')).data)).toBe(0);
    expect(itemsOf((await staff.next('activity.opened')).data)).toBe(2);
    // A connection made now: its snapshot, and whatever the server replays.
    const late = await socketOf(lc, s2);
    expect((await snapshot(late)).activities[0]?.items).toEqual([]);
    const replayed = await socketOf(lc, s2);
    replayed.send('hello', { last_seq: 0 });
    expect(itemsOf((await replayed.next('activity.opened')).data)).toBe(0);
    expect(JSON.stringify([student.messages, late.messages, replayed.messages])).not.toContain('Secret-');

    const paper = JSON.parse((await get(s1, `/activities/${q.id}`)).text) as Question;
    expect(paper.items).toHaveLength(2);
    const again = await socketOf(lc, s1);
    expect((await snapshot(again)).activities[0]?.items).toHaveLength(2);
    expect((await snapshot(await socketOf(lc, lc.teacher))).activities[0]?.items).toHaveLength(2);
    // One student's start gives nothing to another.
    expect((await snapshot(await socketOf(lc, s2))).activities[0]?.items).toEqual([]);
    for (const s of [student, staff, late, replayed, again]) s.ws.close();
  });

  it('a replay after the run left the Durable Object carries no question, also to a student who had a paper', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    const q = await createExam(lc);
    await playQuestion(lc, q);
    await get(s1, `/activities/${q.id}`);
    // What the purge of a settled run removes (Store.deleteUnit), the events of the class not yet expired.
    await runInDurableObject(lc.stub, (_i, state) => {
      for (const t of ['live_submissions', 'live_answers']) state.storage.sql.exec(`DELETE FROM ${t} WHERE activity_id = ?`, q.id);
      state.storage.sql.exec(`DELETE FROM live_units WHERE unit_id = ?`, q.id);
    });
    await evictDurableObject(lc.stub);
    const back = await socketOf(lc, s1);
    back.send('hello', { last_seq: 0 });
    expect(itemsOf((await back.next('activity.opened')).data)).toBe(0);
    expect(JSON.stringify(back.messages)).not.toContain('Secret-');
    back.ws.close();
  });

  it('no list, entry page or home of a student without a paper quotes a question', async () => {
    const lc = await liveCourse(1);
    const [s1 = lc.teacher] = lc.students;
    // Named after its first question, as an exam without a title of its own is.
    const q = await createExam(lc, { title: `${PROMPT} 1` });
    await playQuestion(lc, q);
    for (const path of [
      `/courses/${lc.cid}/activities`,
      `/courses/${lc.cid}`,
      `/courses/${lc.cid}/live`,
      `/activities/${q.id}/exam-entry`,
      `/activities/${q.id}/my-response`,
      `/activities/${q.id}/draft`,
      `/courses/${lc.cid}/me/stats`,
      '/me/home',
    ])
      expect((await get(s1, path)).text, path).not.toContain('Secret-');
  });

  it('a closed exam, revealed or not, shows its questions only to who had a paper', async () => {
    const lc = await liveCourse(2);
    const [s1 = lc.teacher, s2 = lc.teacher] = lc.students;
    const absent = await socketOf(lc, s2);
    const present = await socketOf(lc, s1);
    const q = await createExam(lc);
    await playQuestion(lc, q);
    await get(s1, `/activities/${q.id}`);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    expect((await get(s2, `/activities/${q.id}`)).text).not.toContain('Secret-');
    expect((await get(s1, `/activities/${q.id}`)).text).toContain(PROMPT);

    const revealed = await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    expect(revealed.status).toBe(200);
    const after = await get(s2, `/activities/${q.id}`);
    expect(after.status).toBe(200);
    expect(after.text).not.toContain('Secret-');
    expect((await get(s1, `/activities/${q.id}`)).text).toContain(PROMPT);
    await get(s1, `/courses/${lc.cid}`);
    expect(JSON.stringify(absent.messages)).not.toContain('Secret-');
    absent.ws.close();
    present.ws.close();
  });
});
