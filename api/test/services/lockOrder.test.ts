import { d1 } from '../pg';
/**
 * Every write that touches scores takes its rows in one order: exam, answers by id, papers by id, course (SDD §22.58.2). Grading, a new
 * key and a correction are in routes/scoreCorrections.test.ts; here the writers that change the rows for another reason.
 */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { deleteExpiredInvitation } from '../../src/services/accounts/invitations';
import { mergeData } from '../../src/services/accounts/linking';
import { call } from '../helpers/app';
import { addMember, createCourse, createUser, type TestUser } from '../helpers/fixtures';
import { answer, drainAlarms, liveCourse, type Question } from '../helpers/live';
import { meet, type ScoreRow } from '../helpers/locks';

const T = 1_700_000_000_000;
const BOTH = { other: 'took all' };
const run = (q: string, ...args: unknown[]) =>
  d1
    .prepare(q)
    .bind(...args)
    .run();
const rows = async <R>(q: string, ...args: unknown[]) =>
  (
    await d1
      .prepare(q)
      .bind(...args)
      .all<R>()
  ).results;
const insert = (table: string, values: Record<string, unknown>) => {
  const keys = Object.keys(values);
  return run(`INSERT INTO ${table} (${keys.join(', ')}) VALUES (${keys.map(() => '?').join(', ')})`, ...Object.values(values));
};

async function exam(cid: string, by: TestUser) {
  const id = crypto.randomUUID();
  const itemId = crypto.randomUUID();
  await insert('activities', {
    id,
    course_id: cid,
    kind: 'exam',
    title: 'Quiz',
    status: 'closed',
    status_changed_at: T,
    flushed_at: T,
    created_by: by.id,
    created_at: T,
    updated_at: T,
  });
  await insert('activity_items', { id: itemId, activity_id: id, type: 'text' });
  return { id, itemId };
}

/** One answered paper per entry, written last first: the order in the table is not the one by id. */
async function papers(list: { of: { id: string; itemId: string }; by: TestUser; gradedBy?: TestUser }[]) {
  const made = list.map((p, i) => ({ ...p, sid: `${i}-${crypto.randomUUID()}`, rid: `${i}-${crypto.randomUUID()}` }));
  for (const { of, by, gradedBy, sid, rid } of [...made].reverse()) {
    const paper = { activity_id: of.id, run_no: 1, respondent_key: `u:${by.id}`, user_id: by.id, submitted_at: T };
    await insert('submissions', { id: sid, status: 'graded', total_score: 5, ...paper });
    await insert('responses', {
      id: rid,
      submission_id: sid,
      item_id: of.itemId,
      answer_json: '{}',
      score: 5,
      ...(gradedBy ? { graded_by: gradedBy.id, graded_at: T } : {}),
      ...paper,
    });
  }
  return [...made.map((p): ScoreRow => ['responses', p.rid]), ...made.map((p): ScoreRow => ['submissions', p.sid])];
}

/** Two courses by id, the second one joined first. */
async function twoCourses(teacher: TestUser) {
  const ids = [await createCourse(teacher), await createCourse(teacher)].sort() as [string, string];
  return { ids, locks: ids.map((id): ScoreRow => ['courses', id]) };
}

const owners = async (table: 'responses' | 'submissions') =>
  (
    await rows<{ user_id: string }>(`SELECT user_id FROM ${table} WHERE activity_id IN (SELECT id FROM activities WHERE created_at = ?)`, T)
  ).map((r) => r.user_id);

describe('an account merge meets another writer of the same scores', () => {
  /**
   * A student's two accounts: both sat the first exam (the surviving account's paper is the one dropped, and the exam's counts are
   * taken again), one of them the second, in another course.
   */
  async function students() {
    const teacher = await createUser({ role: 'teacher' });
    const { ids, locks } = await twoCourses(teacher);
    const me = await createUser({ email: `me-${crypto.randomUUID()}@gmail.com` });
    const other = await createUser();
    await addMember(ids[1], other, 'student', 1);
    await addMember(ids[0], other, 'student', 1);
    await addMember(ids[0], me, 'student', 2);
    const shared = await exam(ids[0], teacher);
    const own = await exam(ids[1], teacher);
    const scores = await papers([
      { of: shared, by: me },
      { of: shared, by: other },
      { of: own, by: other },
    ]);
    return { me, other, order: [['activities', shared.id], ...scores, ...locks] as ScoreRow[] };
  }

  it.each(['the exam', 'answer 2', 'answer 3', 'paper 2', 'course 1'])('a student, from %s on', async (what) => {
    const { me, other, order } = await students();
    const from = { 'the exam': 0, 'answer 2': 2, 'answer 3': 3, 'paper 2': 5, 'course 1': 7 }[what];
    expect(await meet(order.slice(from), () => mergeData(env, me.id, other.id, {}))).toEqual({ ...BOTH, act: { moved_courses: 2 } });
    expect(new Set([...(await owners('responses')), ...(await owners('submissions'))])).not.toContain(other.id);
  });

  it.each(['the exam', 'answer 1', 'answer 2', 'course 1'])('a teacher who graded, from %s on', async (what) => {
    const me = await createUser({ role: 'teacher' });
    const other = await createUser({ role: 'teacher' });
    const [a, b] = [await createUser(), await createUser()];
    const { ids, locks } = await twoCourses(other);
    const quiz = await exam(ids[0], other);
    const scores = await papers([
      { of: quiz, by: a, gradedBy: other },
      { of: quiz, by: b, gradedBy: other },
    ]);
    // The papers themselves are not the teacher's: the merge leaves them alone.
    const order: ScoreRow[] = [['activities', quiz.id], ...scores, ...locks];
    const from = { 'the exam': 0, 'answer 1': 1, 'answer 2': 2, 'course 1': 5 }[what];
    expect(await meet(order.slice(from), () => mergeData(env, me.id, other.id, {}))).toEqual({ ...BOTH, act: { moved_courses: 2 } });
    expect(await rows(`SELECT DISTINCT graded_by FROM responses WHERE activity_id = ?`, quiz.id)).toEqual([{ graded_by: me.id }]);
    expect(await rows(`SELECT DISTINCT owner_id FROM courses WHERE id IN (?, ?)`, ...ids)).toEqual([{ owner_id: me.id }]);
  });
});

describe('the deletion of an expired invitation meets another writer of the same scores', () => {
  it.each(['answer 1', 'answer 2', 'paper 1', 'course 1'])('from %s on', async (what) => {
    const teacher = await createUser({ role: 'teacher' });
    const { ids, locks } = await twoCourses(teacher);
    const invited = await createUser({ activated: false });
    await run(`UPDATE users SET invite_expires_at = ? WHERE id = ?`, T, invited.id);
    await addMember(ids[1], invited, 'student', 1);
    await addMember(ids[0], invited, 'student', 1);
    const [first, second] = [await exam(ids[0], teacher), await exam(ids[1], teacher)];
    const scores = await papers([
      { of: first, by: invited },
      { of: second, by: invited },
    ]);
    const order = [...scores, ...locks];
    const from = { 'answer 1': 0, 'answer 2': 1, 'paper 1': 2, 'course 1': 4 }[what];
    expect(await meet(order.slice(from), () => deleteExpiredInvitation(env, invited.id, 'cron'))).toEqual({
      ...BOTH,
      act: 'deleted',
    });
  });
});

describe("a closed quick question's new key meets another writer of the same scores", () => {
  it.each(['answer 1', 'answer 2'])('from %s on', async (what) => {
    const lc = await liveCourse(2);
    const [s1, s2] = lc.students as [TestUser, TestUser];
    const q = await (
      await call('POST', `/courses/${lc.cid}/quick`, { body: { correct: ['A'] }, headers: lc.staffHeaders })
    ).json<Question>();
    const [a = '', b = ''] = q.items[0]?.options.map((o) => o.id) ?? [];
    expect((await answer(s1, q, { options: [a] })).status).toBe(200);
    expect((await answer(s2, q, { options: [b] })).status).toBe(200);
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    const ids = (await rows<{ id: string }>(`SELECT id FROM responses WHERE activity_id = ? ORDER BY id`, q.id)).map((r) => r.id);
    // Rewritten, so that the first by id lies behind the second in the table.
    await run(`UPDATE responses SET rev = rev WHERE id = ?`, ids[0]);
    const order: ScoreRow[] = [...ids.map((id): ScoreRow => ['responses', id]), ['courses', lc.cid]];
    const status = async () =>
      (await call('PATCH', `/activities/${q.id}/live`, { body: { correct: ['B'] }, headers: lc.staffHeaders })).status;
    expect(await meet(order.slice(what === 'answer 1' ? 0 : 1), status)).toEqual({ ...BOTH, act: 200 });
    const marks = await rows<{ user_id: string; is_correct: number }>(
      `SELECT user_id, is_correct FROM responses WHERE activity_id = ?`,
      q.id,
    );
    expect(Object.fromEntries(marks.map((m) => [m.user_id, m.is_correct]))).toEqual({ [s1.id]: 0, [s2.id]: 1 });
  });
});
