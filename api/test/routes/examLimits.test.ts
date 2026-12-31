/** The exam page's limits (cover, watermark, full screen), lifted for one student or, for the cover, for everyone. */
import { describe, expect, it } from 'vitest';
import { loadActivity } from '../../src/services/activities/activities';
import { patchLive } from '../../src/services/activities/live';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createUser, type TestUser } from '../helpers/fixtures';
import {
  advance,
  connect,
  drainAlarms,
  failD1,
  healD1,
  hello,
  liveCourse,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';
import { d1 } from '../pg';

type Json = Record<string, unknown>;
const ON = { monitor: true, monitor_fullscreen: true, cover_on_blur: true, watermark: true };
const LIFTED = { monitor: true, monitor_fullscreen: false, cover_on_blur: false, watermark: false };
const ITEMS = [{ type: 'single', prompt: 'Q', points: 1, options: [{ label: 'a', is_correct: true }, { label: 'b' }] }];

const json = async (res: Response, status = 200): Promise<Json> => {
  expect(res.status, await res.clone().text()).toBe(status);
  return res.json();
};

async function createExam(lc: LiveCourse, exam: Json = {}, status?: 'draft' | 'ready'): Promise<Question> {
  const body = { kind: 'exam', title: 'Quiz', items: ITEMS, duration_sec: 1800, status, exam: { ...ON, ...exam } };
  return (await json(await call('POST', `/courses/${lc.cid}/activities`, { body, headers: lc.staffHeaders }), 201)) as unknown as Question;
}
async function openExam(lc: LiveCourse, exam: Json = {}): Promise<Question> {
  const q = await createExam(lc, exam);
  await playQuestion(lc, q);
  return q;
}
/** What the student's App reads: the paper's settings and the entry page's. */
async function seen(q: Question, s: TestUser): Promise<{ paper: Json; entry: Json }> {
  const headers = await bearer(s);
  const entry = await json(await call('GET', `/activities/${q.id}/exam-entry`, { headers }));
  const paper = await json(await call('GET', `/activities/${q.id}`, { headers }));
  return { paper: paper.exam as Json, entry };
}
const rule = (q: Question, uid: string, no_limits: unknown, headers: Record<string, string>) =>
  call('PUT', `/activities/${q.id}/exam-students/${uid}`, { body: { no_limits }, headers });
const cover = (q: Question, cover_on_blur: unknown, headers: Record<string, string>) =>
  call('PATCH', `/activities/${q.id}/exam-limits`, { body: { cover_on_blur }, headers });
const staffGet = async (lc: LiveCourse, path: string) => json(await call('GET', path, { headers: lc.staffHeaders }));
const audited = async (q: Question, action: string) =>
  (
    await d1
      .prepare(`SELECT details_json FROM audit_events WHERE target_id = ? AND action = ? ORDER BY created_at, id`)
      .bind(q.id, action)
      .all<{ details_json: string }>()
  ).results.map((r) => JSON.parse(r.details_json) as Json);

describe('exam limits', () => {
  it('one student without limits', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [TestUser, TestUser];
    const q = await openExam(lc);
    expect(await seen(q, a)).toMatchObject({ paper: ON, entry: ON });

    expect(await json(await rule(q, a.id, true, lc.staffHeaders))).toEqual({ no_limits: true });
    expect(await seen(q, a)).toMatchObject({ paper: LIFTED, entry: LIFTED });
    expect(await seen(q, b)).toMatchObject({ paper: ON, entry: ON });
    const marked = async () =>
      ((await staffGet(lc, `/activities/${q.id}/monitor`)).students as Json[]).filter((s) => s.no_limits !== false).map((s) => s.user_id);
    expect(await marked()).toEqual([a.id]);
    const rules = async () => (await staffGet(lc, `/activities/${q.id}/seb/settings`)).student_rules;
    expect(await rules()).toEqual([{ user_id: a.id, display_name: expect.any(String) as string, no_limits: true }]);
    // The exam itself is as it was: staff see what is stored.
    expect((await staffGet(lc, `/activities/${q.id}`)).exam).toMatchObject(ON);

    expect(await json(await rule(q, a.id, false, lc.staffHeaders))).toEqual({ no_limits: false });
    expect(await seen(q, a)).toMatchObject({ paper: ON, entry: ON });
    expect(await marked()).toEqual([]);
    expect(await rules()).toEqual([]);
    expect(await audited(q, 'exam.student_rule')).toEqual([
      { user_id: a.id, no_limits: true },
      { user_id: a.id, no_limits: false },
    ]);
  });

  it('a rule is for a student of the course and an exam, whatever its status', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [TestUser];
    const q = await createExam(lc);
    expect((await rule(q, a.id, true, lc.staffHeaders)).status).toBe(200);
    expect((await rule(q, (await createUser()).id, true, lc.staffHeaders)).status).toBe(404);
    expect((await rule(q, lc.teacher.id, true, lc.staffHeaders)).status).toBe(404);
    expect((await rule(q, a.id, 'yes', lc.staffHeaders)).status).toBe(400);
    // It was there before the exam opened.
    await playQuestion(lc, q);
    expect((await seen(q, a)).paper).toMatchObject(LIFTED);
  });

  it('with the monitor off the limits mean nothing to a student', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [TestUser];
    const q = await openExam(lc, { monitor: false });
    const off = { ...LIFTED, monitor: false };
    expect(await seen(q, a)).toMatchObject({ paper: off, entry: off });
    expect((await staffGet(lc, `/activities/${q.id}`)).exam).toMatchObject({ ...ON, monitor: false });
  });

  it('the change reaches the student at once', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [TestUser, TestUser];
    const q = await openExam(lc);
    const sockets = [(await connect(lc, a)).socket, (await connect(lc, b)).socket];
    const [mine, other] = sockets;
    if (!mine || !other) throw new Error('no socket');
    await hello(mine);
    await hello(other);
    await rule(q, a.id, true, lc.staffHeaders);
    expect((await mine.next('course.changed')).data).toEqual({ course_id: lc.cid, scope: 'exam_limits', id: q.id });
    // The cover is for everyone. The classmate's first hint is this one: they heard nothing of the other.
    advance(60_000);
    await cover(q, false, lc.staffHeaders);
    expect((await other.next('course.changed')).data).toEqual({ course_id: lc.cid, scope: 'exam_limits', id: q.id });
    expect(other.messages.filter((m) => m.type === 'course.changed')).toHaveLength(1);
    for (const s of [mine, other]) s.ws.close();
  });

  it('a rule for a draft tells the student nothing, not even its id; one for a ready exam does', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [TestUser];
    const draft = await createExam(lc, {}, 'draft');
    const ready = await createExam(lc, {}, 'ready');
    const { socket } = await connect(lc, a);
    if (!socket) throw new Error('no socket');
    await hello(socket);
    expect((await rule(draft, a.id, true, lc.staffHeaders)).status).toBe(200);
    advance(60_000);
    expect((await rule(ready, a.id, true, lc.staffHeaders)).status).toBe(200);
    expect((await socket.next('course.changed')).data).toEqual({ course_id: lc.cid, scope: 'exam_limits', id: ready.id });
    expect(socket.messages.filter((m) => m.type === 'course.changed')).toHaveLength(1);
    socket.ws.close();
  });

  it.each(['class', 'personal'])('the cover can be lifted while open and never put on (%s time)', async (timing) => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [TestUser, TestUser];
    const q = await createExam(lc, { timing });
    const refused = async () => {
      const res = await cover(q, false, lc.staffHeaders);
      expect(res.status).toBe(409);
      expect(await res.json()).toMatchObject({ error: { code: 'common.errConflict', reason: 'exam.notOpen' } });
    };
    await refused();
    await playQuestion(lc, q);
    const before = (await staffGet(lc, `/activities/${q.id}`)) as { rev: number };
    expect(await staffGet(lc, `/activities/${q.id}/seb/settings`)).toMatchObject({ monitor: { can_uncover: true } });
    expect((await cover(q, true, lc.staffHeaders)).status).toBe(400);
    expect((await seen(q, a)).paper).toMatchObject(ON);

    expect(await json(await cover(q, false, lc.staffHeaders))).toEqual({ cover_on_blur: false });
    const now = { ...ON, cover_on_blur: false };
    for (const s of [a, b]) expect(await seen(q, s)).toMatchObject({ paper: now, entry: now });
    const after = (await staffGet(lc, `/activities/${q.id}`)) as { rev: number; exam: Json };
    expect(after.rev).toBeGreaterThan(before.rev);
    expect(after.exam).toMatchObject({ ...now, timing });
    expect(await staffGet(lc, `/activities/${q.id}/seb/settings`)).toMatchObject({ monitor: { cover_on_blur: false, can_uncover: false } });
    // Again is fine; on again is not.
    expect((await cover(q, false, lc.staffHeaders)).status).toBe(200);
    expect((await cover(q, true, lc.staffHeaders)).status).toBe(400);
    expect(await audited(q, 'exam.limits')).toEqual([{ cover_on_blur: false }, { cover_on_blur: false }]);

    // The live channel settles the exam from its own copy of the settings, taken when it opened.
    expect((await call('POST', `/activities/${q.id}/close`, { body: { force: true }, headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    lc.staffHeaders = await bearer(lc.teacher);
    expect(await staffGet(lc, `/activities/${q.id}`)).toMatchObject({ status: 'closed', exam: { ...now, timing } });
    await refused();
    // Nor does playing it again bring the cover back.
    await playQuestion(lc, q);
    expect((await seen(q, a)).paper).toMatchObject(now);
  });

  it('adding time from an older read of the exam does not bring the cover back', async () => {
    const lc = await liveCourse(1);
    const q = await openExam(lc, { timing: 'personal' });
    const env = testEnv();
    const known = await loadActivity(env, q.id);
    expect((await cover(q, false, lc.staffHeaders)).status).toBe(200);
    await patchLive(env, q.id, { extend_sec: 300 }, known);
    expect((await staffGet(lc, `/activities/${q.id}`)).exam).toMatchObject({ ...ON, cover_on_blur: false, timing: 'personal' });
    expect(await staffGet(lc, `/activities/${q.id}/monitor`)).toMatchObject({ duration_sec: 2100 });
  });

  // JSON takes half a surrogate pair and a NUL, jsonb neither; a backslash someone typed is no escape.
  it.each([
    ['a NUL', 'Pool \u0000 A', 'Pool \ufffd A'],
    ['half a surrogate pair', 'Pool \ud83d A', 'Pool \ufffd A'],
    ['both, after a backslash', '\\\u0000\\\\\udc00\ud83d', '\\\ufffd\\\\\ufffd\ufffd'],
    ['an emoji and typed backslashes', 'C:\\new 😀 \\u0000 \\\\ud83d "é"', 'C:\\new 😀 \\u0000 \\\\ud83d "é"'],
  ])('a draw group titled with %s stops no change of the settings', async (_name, title, kept) => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [TestUser];
    const items = [1, 2].map((n) => ({ ...ITEMS[0], prompt: `Q${n}`, draw_group: 'a' }));
    const exam = { ...ON, timing: 'personal', cover_on_blur: false, draw_groups: [{ key: 'a', title, pick: 1 }] };
    const body = { kind: 'exam', title: 'Quiz', items, duration_sec: 1800, exam };
    const q = (await json(
      await call('POST', `/courses/${lc.cid}/activities`, { body, headers: lc.staffHeaders }),
      201,
    )) as unknown as Question;
    const monitor = { enabled: true, fullscreen: true, cover_on_blur: true };
    const saved = await call('PUT', `/activities/${q.id}/seb/settings`, { body: { mode: 'off', monitor }, headers: lc.staffHeaders });
    expect(await json(saved)).toMatchObject({ monitor: { cover_on_blur: true } });
    await playQuestion(lc, q);
    await seen(q, a);
    expect((await cover(q, false, lc.staffHeaders)).status).toBe(200);
    await json(await call('PATCH', `/activities/${q.id}/live`, { body: { extend_sec: 300 }, headers: lc.staffHeaders }));
    expect((await call('POST', `/activities/${q.id}/close`, { body: { force: true }, headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    lc.staffHeaders = await bearer(lc.teacher);
    expect(await staffGet(lc, `/activities/${q.id}`)).toMatchObject({
      status: 'closed',
      exam: { ...ON, cover_on_blur: false, timing: 'personal', draw_groups: [{ key: 'a', title: kept, pick: 1 }] },
    });
  });

  it('added time and the settle alone take such a title too', async () => {
    const lc = await liveCourse(1);
    const items = [1, 2].map((n) => ({ ...ITEMS[0], prompt: `Q${n}`, draw_group: 'a' }));
    const exam = { timing: 'personal', draw_groups: [{ key: 'a', title: '\u0000\ud83d', pick: 1 }] };
    const body = { kind: 'exam', title: 'Quiz', items, duration_sec: 1800, exam };
    const make = async () => {
      const res = await call('POST', `/courses/${lc.cid}/activities`, { body, headers: await bearer(lc.teacher) });
      const q = (await json(res, 201)) as unknown as Question;
      await playQuestion(lc, q);
      return q;
    };
    const settled = async (q: Question) => {
      await json(await call('POST', `/activities/${q.id}/close`, { body: { force: true }, headers: lc.staffHeaders }));
      await drainAlarms(lc.stub);
      lc.staffHeaders = await bearer(lc.teacher);
      return (await staffGet(lc, `/activities/${q.id}`)).status;
    };
    expect(await settled(await make())).toBe('closed');
    const q = await make();
    await json(await call('PATCH', `/activities/${q.id}/live`, { body: { extend_sec: 300 }, headers: lc.staffHeaders }));
    expect(await settled(q)).toBe('closed');
  });

  it('a student who left the course is not listed: their rule could not be changed', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [TestUser, TestUser];
    const q = await createExam(lc);
    for (const s of [a, b]) expect((await rule(q, s.id, true, lc.staffHeaders)).status).toBe(200);
    await d1
      .prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`)
      .bind(lc.cid, a.id)
      .run();
    expect((await rule(q, a.id, false, lc.staffHeaders)).status).toBe(404);
    expect((await staffGet(lc, `/activities/${q.id}/seb/settings`)).student_rules).toMatchObject([{ user_id: b.id }]);
  });

  it('the cover is lifted with its audit row or not at all; a refusal leaves none', async () => {
    const lc = await liveCourse(1);
    const q = await createExam(lc);
    expect((await cover(q, false, lc.staffHeaders)).status).toBe(409);
    expect(await audited(q, 'exam.limits')).toEqual([]);
    await playQuestion(lc, q);
    failD1((_op, sql) => /insert into "audit_events"/i.test(sql));
    expect((await cover(q, false, lc.staffHeaders)).status).toBeGreaterThanOrEqual(500);
    healD1();
    expect((await staffGet(lc, `/activities/${q.id}`)).exam).toMatchObject(ON);
    expect((await cover(q, false, lc.staffHeaders)).status).toBe(200);
    expect(await audited(q, 'exam.limits')).toHaveLength(1);
  });

  it('students may do neither', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students as [TestUser];
    const q = await openExam(lc);
    const headers = await bearer(a);
    for (const res of [await rule(q, a.id, true, headers), await cover(q, false, headers)]) {
      expect(res.status).toBe(403);
      expect(await errCode(res)).toBe('common.errForbidden');
    }
    expect((await seen(q, a)).paper).toMatchObject(ON);
  });
});
