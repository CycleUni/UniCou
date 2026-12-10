/** After-class report, pacing timeline and pre/post gain (SDD §22.52.4). */
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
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

/** Plays a question: the first `right` students answer B (correct), the next up to `answered` answer A. */
async function run(lc: LiveCourse, q: Question, answered: number, right: number) {
  await playQuestion(lc, q);
  for (const [i, s] of lc.students.slice(0, answered).entries())
    expect((await answer(s, q, { options: [opt(q, i < right ? 'B' : 'A')] })).status).toBe(200);
}
async function close(lc: LiveCourse, q: Question) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
}
const question = (lc: LiveCourse, over: Record<string, unknown> = {}) =>
  createQuestion(lc, over, {
    options: [
      { label: 'A', misconception: '混淆' },
      { label: 'B', is_correct: true },
    ],
  });

const get = async <T>(lc: LiveCourse, path: string): Promise<T> => {
  const res = await call('GET', `/courses/${lc.cid}${path}`, { headers: lc.staffHeaders });
  if (res.status !== 200) throw new Error(`${res.status} ${await res.text()}`);
  return res.json<T>();
};
interface Report {
  students: number;
  participants: number | null;
  participation_rate: number | null;
  correct_rate: number | null;
  timeline: {
    activity_id: string;
    minute: number;
    answered: number;
    participation_rate: number;
    correct_rate: number | null;
    suppressed: boolean;
  }[];
  misconceptions: { label: string; picks: number }[];
}
const sessionsOf = (lc: LiveCourse) => get<{ items: { id: string; activity_count: number }[] }>(lc, '/class-sessions');

describe('class report', () => {
  it('lays a session out over time with participation, correct rates, misconceptions and the gain', async () => {
    const lc = await liveCourse(10);
    const pre = await question(lc, { title: '前測' });
    await run(lc, pre, 8, 2);
    await close(lc, pre);
    advance(10 * 60_000);
    lc.staffHeaders = await bearer(lc.teacher);
    const post = await question(lc, { title: '後測' });
    await run(lc, post, 6, 5);
    // Still running: not in the report.
    expect((await sessionsOf(lc)).items).toMatchObject([{ activity_count: 1 }]);
    await close(lc, post);

    const [session] = (await sessionsOf(lc)).items;
    const r = await get<Report>(lc, `/class-sessions/${session?.id}/report`);
    expect(r).toMatchObject({ students: 10, participants: 8, participation_rate: 0.8, correct_rate: 0.5 });
    expect(r.timeline).toMatchObject([
      { activity_id: pre.id, minute: 0, answered: 8, participation_rate: 0.8, correct_rate: 0.25 },
      { activity_id: post.id, minute: 10, answered: 6, participation_rate: 0.6, correct_rate: 0.8333 },
    ]);
    expect(r.misconceptions).toEqual([{ label: '混淆', picks: 7 }]);
    for (const s of lc.students) expect(JSON.stringify(r)).not.toContain(s.id);

    // The six who answered both: 2 of 6 right before, 5 of 6 after.
    expect(await get(lc, `/learning-gain?pre=${pre.id}&post=${post.id}`)).toMatchObject({
      status: 'ok',
      matched: 6,
      pre_rate: 0.3333,
      post_rate: 0.8333,
      gain: 0.75,
    });
  });

  it('gives nothing about an anonymous question with a handful of answers, and never matches it to a named one', async () => {
    const lc = await liveCourse(6);
    const anon = await question(lc, { anonymous: true });
    await run(lc, anon, 3, 0);
    await close(lc, anon);
    const [session] = (await sessionsOf(lc)).items;
    const r = await get<Report>(lc, `/class-sessions/${session?.id}/report`);
    expect(r).toMatchObject({ participants: null, participation_rate: null, correct_rate: null, misconceptions: [] });
    expect(r.timeline).toMatchObject([{ suppressed: true, correct_rate: null, answered: 3 }]);

    const named = await question(lc);
    await run(lc, named, 6, 6);
    await close(lc, named);
    expect(await get(lc, `/learning-gain?pre=${anon.id}&post=${named.id}`)).toMatchObject({ status: 'not_comparable', matched: null });
    const other = await question(lc);
    await run(lc, other, 4, 4);
    await close(lc, other);
    expect(await get(lc, `/learning-gain?pre=${named.id}&post=${other.id}`)).toMatchObject({ status: 'insufficient_data', pre_rate: null });
  });

  it('is for the course staff, and only reports this course', async () => {
    const lc = await liveCourse(1);
    const elsewhere = await liveCourse(1);
    const q = await question(elsewhere);
    await run(elsewhere, q, 1, 1);
    await close(elsewhere, q);
    const [theirs] = (await sessionsOf(elsewhere)).items;
    const student = lc.students[0] as TestUser;
    expect((await call('GET', `/courses/${lc.cid}/class-sessions`, { headers: await bearer(student) })).status).toBe(403);
    expect((await call('GET', `/courses/${lc.cid}/class-sessions/${theirs?.id}/report`, { headers: lc.staffHeaders })).status).toBe(404);
    expect((await call('GET', `/courses/${lc.cid}/learning-gain?pre=${q.id}&post=${q.id}`, { headers: lc.staffHeaders })).status).toBe(404);
  });
});
