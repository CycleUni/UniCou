/** teacher:grades through the gateway (docs/11-mcp-server.md §4.3.3, §8): who may, what is written down, and putting it back. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import type { McpScope } from '../../src/mcp/contract';
import { DEFAULT_ALERT_CONFIG } from '../../src/schemas/alerts';
import { evaluateCourse } from '../../src/services/alerts/alerts';
import { call, fakeQueue } from '../helpers/app';
import { addMember, bearer, createUser, type TestUser } from '../helpers/fixtures';
import { drainAlarms, liveCourse, playQuestion, uploadFile, type LiveCourse, type Question } from '../helpers/live';
import { d1 } from '../pg';
import { changesOf, field, ok, undo, via, type Answer } from './helpers';

const GRADES: McpScope[] = ['teacher:grades'];
const get = async (lc: LiveCourse, path: string) => (await call('GET', path, { headers: lc.staffHeaders })).json<Answer>();
const newest = async (lc: LiveCourse) => (await changesOf(lc.teacher, lc.cid))[0];
/** Taken back by another member of the staff, who reads in another language. */
async function undone(lc: LiveCourse) {
  const ta = await createUser({ role: 'ta', locale: 'en' });
  await addMember(lc.cid, ta, 'ta');
  const res = await undo(ta, (await newest(lc))?.id);
  expect(res.status, await res.text()).toBe(204);
}

/** A closed exam: a short answer the key grades, and an essay. Each student wrote `texts[i]`. */
async function exam(lc: LiveCourse, texts: string[]) {
  const made = await call('POST', `/courses/${lc.cid}/activities`, {
    body: {
      kind: 'exam',
      title: 'Midterm',
      items: [
        { type: 'text', prompt: 'Capital?', points: 2, correct_text: 'Taipei' },
        { type: 'text', prompt: 'Why?', points: 10 },
      ],
    },
    headers: lc.staffHeaders,
  });
  const q = await made.json<{ id: string; items: { id: string }[] }>();
  await playQuestion(lc, q as unknown as Question);
  for (const [i, text] of texts.entries()) {
    const res = await call('POST', `/activities/${q.id}/submission`, {
      body: { answers: q.items.map((it) => ({ item_id: it.id, answer: { text } })) },
      headers: { ...(await bearer(lc.students[i] as TestUser)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(res.status).toBe(200);
  }
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders, body: { force: true } })).status).toBe(200);
  await drainAlarms(lc.stub);
  const response = async (i: number, item: number) => {
    const { results } = await get(lc, `/activities/${q.id}/responses?item=${q.items[item]?.id}&user=${lc.students[i]?.id}`);
    return results[0] as unknown as { response_id: string; score: number | null; grade_rev: number };
  };
  return { id: q.id, items: q.items.map((it) => it.id), response };
}

describe('grades', () => {
  it('of an answer: whose, from what to what, and back to the automatic or the former score', async () => {
    const lc = await liveCourse(2);
    const q = await exam(lc, ['Taipei', 'Taichung']);
    const s = lc.students[1] as TestUser;
    const grade = async (item: number, score: number | null) => {
      const r = await q.response(1, item);
      return ok(via(lc.teacher, GRADES, 'PATCH', `/responses/${r.response_id}/grade`, { score, rev: r.grade_rev }));
    };
    const scoreOf = async (item: number) => (await q.response(1, item)).score;

    expect(await scoreOf(0)).toBe(0);
    await grade(0, 1);
    const change = await newest(lc);
    expect(change).toMatchObject({ target: 'grade', action: 'edit', can_undo: true, by: { id: lc.teacher.id } });
    expect(change?.title).toMatch(/ · Midterm #1$/);
    expect(field(change, 'score')).toEqual({ field: 'score', before: 0, after: 1 });
    await undone(lc);
    expect(await scoreOf(0)).toBe(0);
    const { response_id } = await q.response(1, 0);
    expect(await get(lc, `/responses/${response_id}/grade`)).toMatchObject({
      user_id: s.id,
      course_id: lc.cid,
      item_no: 1,
      points: 2,
      graded_by_hand: false,
    });

    await grade(1, 6);
    await grade(1, 8);
    expect(field(await newest(lc), 'score')).toEqual({ field: 'score', before: 6, after: 8 });
    await undone(lc);
    expect(await scoreOf(1)).toBe(6);
    // The earlier one as well, although the score was saved twice since.
    const earlier = (await changesOf(lc.teacher, lc.cid)).find((c) => field(c, 'score')?.after === 6);
    expect((await undo(lc.teacher, earlier?.id)).status).toBe(204);
    expect(await scoreOf(1)).toBeNull();
  });

  it('of an assignment: score and feedback', async () => {
    const lc = await liveCourse(1);
    const s = lc.students[0] as TestUser;
    const hw = await (
      await call('POST', `/courses/${lc.cid}/assignments`, {
        body: { title: 'Essay', status: 'published', max_score: 100 },
        headers: lc.staffHeaders,
      })
    ).json<{ id: string }>();
    const path = `/assignments/${hw.id}/submissions/${s.id}/grade`;
    expect((await call('GET', path, { headers: lc.staffHeaders })).status).toBe(404);
    const file = await uploadFile(lc, s, 'assignment_submission');
    await call('PUT', `/assignments/${hw.id}/my-submission`, { body: { file_ids: [file] }, headers: await bearer(s) });
    await ok(via(lc.teacher, GRADES, 'PUT', path, { score: 70, feedback: 'Fine' }));
    await ok(via(lc.teacher, GRADES, 'PUT', path, { score: 90, feedback: 'Good' }));
    const change = await newest(lc);
    expect(change?.title).toMatch(/ · Essay$/);
    expect(field(change, 'score')).toEqual({ field: 'score', before: 70, after: 90 });
    expect(field(change, 'feedback')).toEqual({ field: 'feedback', before: 'Fine', after: 'Good' });
    await undone(lc);
    expect(await get(lc, path)).toMatchObject({ user_id: s.id, score: 70, feedback: 'Fine' });
    await undo(lc.teacher, (await changesOf(lc.teacher, lc.cid))[1]?.id);
    expect(await get(lc, path)).toMatchObject({ score: null });
  });

  it('of an assignment are shown to the students, and hidden again', async () => {
    const lc = await liveCourse(1);
    const hw = await (
      await call('POST', `/courses/${lc.cid}/assignments`, {
        body: { title: 'Essay', status: 'published', max_score: 10 },
        headers: lc.staffHeaders,
      })
    ).json<{ id: string; rev: number }>();
    await ok(via(lc.teacher, GRADES, 'PATCH', `/assignments/${hw.id}`, { rev: hw.rev, scores_released: true }));
    expect(field(await newest(lc), 'scores_released')).toEqual({ field: 'scores_released', before: false, after: true });
    await undone(lc);
    expect((await get(lc, `/courses/${lc.cid}/assignments`)).results[0]).toMatchObject({ id: hw.id, scores_released: false });
    const renamed = via(lc.teacher, GRADES, 'PATCH', `/assignments/${hw.id}`, { rev: 2, title: 'x' });
    await expect(renamed).rejects.toThrow('forbidden');
  });

  it('of everyone, by a correction: listed student by student, and not taken back', async () => {
    const lc = await liveCourse(2);
    const q = await exam(lc, ['Taipei', 'Taichung']);
    const at = `/activities/${q.id}/items/${q.items[0]}/corrections`;
    const change = { op: 'set_key', correct_text: 'Taichung' };
    const { digest } = await ok(via(lc.teacher, GRADES, 'POST', `${at}:preview`, { change }));
    expect(await changesOf(lc.teacher, lc.cid)).toEqual([]);
    const { correction } = await ok(via(lc.teacher, GRADES, 'POST', at, { change, reason: 'Wrong key', digest }));
    const noted = await newest(lc);
    expect(noted).toMatchObject({ target: 'grade', action: 'create', target_id: correction.id, title: '#1 · Wrong key', can_undo: false });
    const changes = field(noted, 'changes')?.after as { user_id: string; item_before: number; item_after: number }[];
    expect(Object.fromEntries(changes.map((c) => [c.user_id, [c.item_before, c.item_after]]))).toEqual({
      [lc.students[0]?.id ?? '']: [2, 0],
      [lc.students[1]?.id ?? '']: [0, 2],
    });
    expect((await ok(via(lc.teacher, GRADES, 'GET', `/activities/${q.id}/corrections`))).results).toHaveLength(1);
  });
});

describe('how grades and warnings are worked out', () => {
  it('scheme and alert rules are put back whole', async () => {
    const lc = await liveCourse(1);
    for (const [path, body] of [
      [
        'grade-scheme',
        {
          weights: { attendance: 0, answer_rate: 0, correct_rate: 0, exam: 100, homework: 0, peer: 0 },
          attendance: { late_credit: 50, leave_credit: null },
          visible_to_students: false,
        },
      ],
      ['alert-settings', { ...DEFAULT_ALERT_CONFIG, enabled: false, department: 'CS' }],
    ] as const) {
      const at = `/courses/${lc.cid}/${path}`;
      const { rev, updated_at: _a, ...before } = await get(lc, at);
      await ok(via(lc.teacher, GRADES, 'PUT', at, { ...body, rev }));
      expect(await newest(lc)).toMatchObject({
        target: path === 'grade-scheme' ? 'grade_scheme' : 'alert',
        action: 'edit',
        can_undo: true,
      });
      expect(await get(lc, at)).toMatchObject(body);
      await undone(lc);
      const { rev: _r, updated_at: _b, ...after } = await get(lc, at);
      expect(after).toEqual(before);
    }
  });

  it('an alert is handled and put back; a care message is noted without its text', async () => {
    const lc = await liveCourse(1);
    const s = lc.students[0] as TestUser;
    const old = Date.now() - 60 * 86_400_000;
    await d1.prepare('UPDATE course_members SET created_at = ? WHERE course_id = ?').bind(old, lc.cid).run();
    for (const i of [1, 2, 3]) {
      const id = crypto.randomUUID();
      const t = old + i * 86_400_000;
      await d1
        .prepare(
          `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, opened_at, status_changed_at, flushed_at, created_by, created_at)
           VALUES (?, ?, 'S', 'quick', 'closed', 5, 10, ?, ?, ?, ?, ?)`,
        )
        .bind(id, lc.cid, t, t, t, lc.teacher.id, t)
        .run();
      await d1
        .prepare(`INSERT INTO attendance_records (attendance_id, user_id, status, updated_at) VALUES (?, ?, 'absent', ?)`)
        .bind(id, s.id, t)
        .run();
    }
    await evaluateCourse(env, lc.cid);
    const list = `/courses/${lc.cid}/alerts`;
    const alert = (await ok(via(lc.teacher, GRADES, 'GET', list))).results[0] as Answer;
    const at = `${list}/${alert.id}`;
    await ok(via(lc.teacher, GRADES, 'PATCH', at, { rev: alert.rev, status: 'cared', note: 'Called' }));
    expect(await newest(lc)).toMatchObject({ target: 'alert', target_id: alert.id, can_undo: true });
    await undone(lc);
    expect((await get(lc, list)).results.find((a) => a.id === alert.id)).toMatchObject({
      status: 'open',
      note: alert.note,
    });
    const { queue, sent } = fakeQueue();
    const push = { UNICOU_PUSH_QUEUE: queue, FCM_SERVICE_ACCOUNT: '{"client_email":"x","private_key":"y"}' };
    await d1
      .prepare(`INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, 'ios', 1, 1)`)
      .bind(crypto.randomUUID(), s.id)
      .run();
    await ok(via(lc.teacher, GRADES, 'POST', `${at}/care`, { message: 'SECRET-WORDS' }, push));
    expect(JSON.stringify(sent)).toContain('SECRET-WORDS');
    expect(await newest(lc)).toMatchObject({ target: 'alert', can_undo: false });
    expect(JSON.stringify(await changesOf(lc.teacher, lc.cid))).not.toContain('SECRET-WORDS');

    const warning = `/courses/${lc.cid}/early-warning`;
    const before = (await get(lc, warning)).students.find((x) => x.user_id === s.id);
    expect(before).toMatchObject({ decision: null });
    await ok(via(lc.teacher, GRADES, 'PUT', `${warning}/${s.id}`, { decision: 'confirmed', note: 'Talk' }));
    expect(field(await newest(lc), 'decision')).toEqual({ field: 'decision', before: null, after: 'confirmed' });
    await undone(lc);
    expect((await get(lc, warning)).students.find((x) => x.user_id === s.id)).toMatchObject({ decision: null });
  });
});

it('students, outsiders and connections without the scope grade nothing', async () => {
  const lc = await liveCourse(1);
  const q = await exam(lc, ['Taipei']);
  const r = await q.response(0, 1);
  const outsider = await createUser({ role: 'teacher' });
  const s = lc.students[0] as TestUser;
  const scheme = { ...(await get(lc, `/courses/${lc.cid}/grade-scheme`)) };
  for (const [method, path, body] of [
    ['PATCH', `/responses/${r.response_id}/grade`, { score: 10, rev: r.grade_rev }],
    ['PUT', `/courses/${lc.cid}/grade-scheme`, scheme],
  ] as const) {
    expect((await via(outsider, GRADES, method, path, body)).status).toBe(404);
    await expect(via(lc.teacher, ['teacher:read', 'teacher:students'], method, path, body)).rejects.toThrow('forbidden');
    const asStudent = await via(s, GRADES, method, path, body).then(
      (x) => x.status,
      (e: unknown) => (e as Error).message,
    );
    expect([403, 'forbidden', 'role_not_allowed']).toContain(asStudent);
  }
  expect((await q.response(0, 1)).score).toBe(r.score);
  expect(await changesOf(lc.teacher, lc.cid)).toEqual([]);
});
