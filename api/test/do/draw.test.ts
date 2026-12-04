/** M5-B08 random draws (T-INT-01, T-INT-02, S-INT-01 `you` flag; SDD §9.2, §9.4 draw.result, §10.10). */
import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { DrawResult } from '../../src/durable-objects/live/units/draw';
import { pickDistinct, randomBelow } from '../../src/durable-objects/live/units/draw';
import { uuidv7 } from '../../src/lib/ids';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  answer,
  connect,
  createQuestion,
  drainAlarms,
  liveCourse,
  opt,
  playQuestion,
  type LiveCourse,
  type TestSocket,
} from '../helpers/live';

afterEach(() => {
  vi.restoreAllMocks();
});

const draw = (lc: LiveCourse, body: Record<string, unknown>, headers = lc.staffHeaders) =>
  call('POST', `/courses/${lc.cid}/draws`, { body, headers });

async function socketFor(lc: LiveCourse, user: { id: string }): Promise<TestSocket> {
  const { socket } = await connect(lc, user);
  if (socket === null) throw new Error('no socket');
  socket.send('hello', {});
  await socket.next('snapshot');
  return socket;
}

async function removeMember(cid: string, uid: string): Promise<void> {
  await env.UNICOU_DB.prepare(`UPDATE course_members SET status = 'removed', removed_at = ?3 WHERE course_id = ?1 AND user_id = ?2`)
    .bind(cid, uid, Date.now())
    .run();
}

async function addGroup(cid: string, name: string, userIds: string[]): Promise<string> {
  const gid = uuidv7();
  await env.UNICOU_DB.batch([
    env.UNICOU_DB.prepare(`INSERT INTO groups (id, course_id, name, sort, created_at) VALUES (?, ?, ?, 0, ?)`).bind(
      gid,
      cid,
      name,
      Date.now(),
    ),
    ...userIds.map((u) =>
      env.UNICOU_DB.prepare(`INSERT INTO group_members (group_id, user_id, course_id) VALUES (?, ?, ?)`).bind(gid, u, cid),
    ),
  ]);
  return gid;
}

describe('selection', () => {
  it('uses crypto.getRandomValues, never Math.random', () => {
    const spy = vi.spyOn(crypto, 'getRandomValues');
    vi.spyOn(Math, 'random').mockImplementation(() => {
      throw new Error('Math.random used');
    });
    const picked = pickDistinct([1, 2, 3, 4, 5, 6], 4);
    expect(new Set(picked).size).toBe(4);
    expect(spy).toHaveBeenCalled();
  });

  it('picks without replacement and never more than the pool', () => {
    expect(pickDistinct(['a', 'b'], 10).sort()).toEqual(['a', 'b']);
    expect(pickDistinct([], 3)).toEqual([]);
    for (let i = 0; i < 50; i++) expect(new Set(pickDistinct([...Array(20).keys()], 10)).size).toBe(10);
  });

  it('is roughly uniform (unbiased bound)', () => {
    const n = 3;
    const counts = [0, 0, 0];
    for (let i = 0; i < 6000; i++) {
      const k = randomBelow(n);
      counts[k] = (counts[k] ?? 0) + 1;
    }
    for (const c of counts) expect(c).toBeGreaterThan(1700);
    expect(() => randomBelow(0)).toThrow();
  });
});

describe('POST /courses/{cid}/draws', () => {
  it('scope=all draws distinct active students and pushes draw.result with a per-recipient `you`', async () => {
    const lc = await liveCourse(4);
    const [s0, s1, s2, s3] = lc.students as [
      LiveCourse['students'][number],
      LiveCourse['students'][number],
      LiveCourse['students'][number],
      LiveCourse['students'][number],
    ];
    await removeMember(lc.cid, s3.id);
    const staff = await socketFor(lc, lc.teacher);
    const st0 = await socketFor(lc, s0);

    const res = await draw(lc, { scope: 'all', count: 10 });
    expect(res.status).toBe(200);
    const body = await res.json<DrawResult>();
    expect(body).toMatchObject({ scope: 'all', activity_id: null, requested: 10, pool_size: 3, groups: [] });
    expect(body).not.toHaveProperty('you');
    expect(body.users.map((u) => u.user_id).sort()).toEqual([s0.id, s1.id, s2.id].sort());
    expect(Object.keys(body.users[0] ?? {}).sort()).toEqual(['display_name', 'seat_no', 'user_id']);

    const ev = await staff.next('draw.result');
    expect(ev.data).toMatchObject({ draw_id: body.draw_id, you: false });
    expect(ev.data.users).toEqual(body.users);
    expect((await st0.next('draw.result')).data).toMatchObject({ draw_id: body.draw_id, you: true });
  });

  it('only the drawn student gets you=true; replay after reconnect keeps the flag', async () => {
    const lc = await liveCourse(3);
    const socks = await Promise.all(lc.students.map((s) => socketFor(lc, s)));
    const body = await (await draw(lc, { scope: 'all', count: 1 })).json<DrawResult>();
    expect(body.users).toHaveLength(1);
    const winner = body.users[0]?.user_id;
    const events = await Promise.all(socks.map((s) => s.next('draw.result')));
    events.forEach((e, i) => {
      expect(e.data.you).toBe(lc.students[i]?.id === winner);
    });

    // A drawn student reconnecting with last_seq just before the event gets it replayed, still personalised.
    const idx = lc.students.findIndex((s) => s.id === winner);
    const seq = events[idx]?.seq ?? 0;
    const { socket } = await connect(lc, lc.students[idx] ?? { id: '' });
    socket?.send('hello', { last_seq: seq - 1 });
    expect((await socket?.next('draw.result'))?.data).toMatchObject({ draw_id: body.draw_id, you: true });
  });

  it('writes an audit row and nothing else to D1', async () => {
    const lc = await liveCourse(2);
    const body = await (await draw(lc, { scope: 'all', count: 2 })).json<DrawResult>();
    const row = await env.UNICOU_DB.prepare(
      `SELECT actor_id, course_id, action, target_type, details_json FROM audit_events WHERE target_id = ?`,
    )
      .bind(body.draw_id)
      .first<{ actor_id: string; course_id: string; action: string; target_type: string; details_json: string }>();
    expect(row).toMatchObject({ actor_id: lc.teacher.id, course_id: lc.cid, action: 'draw.create', target_type: 'draw' });
    expect(JSON.parse(row?.details_json ?? '{}')).toMatchObject({ scope: 'all', requested: 2, pool_size: 2 });
  });

  it('scope=group draws non-empty groups; members of drawn groups get you=true', async () => {
    const lc = await liveCourse(4);
    const [s0, s1, s2, s3] = lc.students.map((s) => s.id) as [string, string, string, string];
    await removeMember(lc.cid, s3);
    const g1 = await addGroup(lc.cid, 'G1', [s0, s1]);
    const g2 = await addGroup(lc.cid, 'G2', [s2]);
    await addGroup(lc.cid, 'G3', [s3]); // only a removed member → not eligible
    const st2 = await socketFor(lc, lc.students[2] ?? { id: '' });

    const body = await (await draw(lc, { scope: 'group', count: 5 })).json<DrawResult>();
    expect(body).toMatchObject({ scope: 'group', pool_size: 2, users: [] });
    expect(body.groups.map((g) => g.group_id).sort()).toEqual([g1, g2].sort());
    expect(
      body.groups
        .find((g) => g.group_id === g1)
        ?.members.map((m) => m.user_id)
        .sort(),
    ).toEqual([s0, s1].sort());
    expect((await st2.next('draw.result')).data).toMatchObject({ you: true });

    const one = await (await draw(lc, { scope: 'group', count: 1 })).json<DrawResult>();
    expect(one.groups).toHaveLength(1);
    expect((await st2.next('draw.result')).data.you).toBe(one.groups[0]?.group_id === g2);
  });

  it('scope=group with no groups → 409 draw.errEmptyPool', async () => {
    const lc = await liveCourse(2);
    const res = await draw(lc, { scope: 'group', count: 1 });
    expect(res.status).toBe(409);
    expect(await errCode(res)).toBe('draw.errEmptyPool');
  });

  it('scope=answered reads respondents of the current run from the DO while live, from D1 after settle', async () => {
    const lc = await liveCourse(4);
    const [s0, s1, s2, s3] = lc.students as [
      LiveCourse['students'][number],
      LiveCourse['students'][number],
      LiveCourse['students'][number],
      LiveCourse['students'][number],
    ];
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    for (const s of [s0, s1, s3]) expect((await answer(s, q, { options: [opt(q, 'A')] })).status).toBe(200);
    await removeMember(lc.cid, s3.id); // answered, then removed → excluded

    const live = await (await draw(lc, { scope: 'answered', activity_id: q.id, count: 10 })).json<DrawResult>();
    expect(live).toMatchObject({ scope: 'answered', activity_id: q.id, pool_size: 2 });
    expect(live.users.map((u) => u.user_id).sort()).toEqual([s0.id, s1.id].sort());

    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    const settled = await env.UNICOU_DB.prepare(`SELECT status FROM activities WHERE id = ?`).bind(q.id).first<{ status: string }>();
    expect(settled?.status).toBe('closed');
    const d1 = await (await draw(lc, { scope: 'answered', activity_id: q.id, count: 10 })).json<DrawResult>();
    expect(d1.users.map((u) => u.user_id).sort()).toEqual([s0.id, s1.id].sort());
    expect(d1.users.map((u) => u.user_id)).not.toContain(s2.id);

    // a new run (T-LIVE-13 reset bumps run_no) has no respondents yet
    await env.UNICOU_DB.prepare(`UPDATE activities SET run_no = run_no + 1 WHERE id = ?`).bind(q.id).run();
    const empty = await draw(lc, { scope: 'answered', activity_id: q.id, count: 1 });
    expect(empty.status).toBe(409);
    expect(await errCode(empty)).toBe('draw.errEmptyPool');
  });

  it('scope=option (T-INT-03) draws only among students who picked that option, live and after settle', async () => {
    const lc = await liveCourse(4);
    const [s0, s1, s2, s3] = lc.students as [
      LiveCourse['students'][number],
      LiveCourse['students'][number],
      LiveCourse['students'][number],
      LiveCourse['students'][number],
    ];
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    for (const s of [s0, s1]) expect((await answer(s, q, { options: [opt(q, 'A')] })).status).toBe(200);
    expect((await answer(s2, q, { options: [opt(q, 'B')] })).status).toBe(200);
    expect((await answer(s3, q, { options: [opt(q, 'A')] })).status).toBe(200);
    await removeMember(lc.cid, s3.id);

    const st = await socketFor(lc, s0);
    const live = await (await draw(lc, { scope: 'option', activity_id: q.id, option_id: opt(q, 'A'), count: 10 })).json<DrawResult>();
    expect(live).toMatchObject({ scope: 'option', activity_id: q.id, option_id: opt(q, 'A'), pool_size: 2 });
    expect(live.users.map((u) => u.user_id).sort()).toEqual([s0.id, s1.id].sort());
    expect((await st.next('draw.result')).data).toMatchObject({ you: true, option_id: opt(q, 'A') });

    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    const d1 = await (await draw(lc, { scope: 'option', activity_id: q.id, option_id: opt(q, 'B'), count: 10 })).json<DrawResult>();
    expect(d1.users.map((u) => u.user_id)).toEqual([s2.id]);

    const none = await draw(lc, { scope: 'option', activity_id: q.id, option_id: opt(q, 'D'), count: 1 });
    expect(await errCode(none)).toBe('draw.errEmptyPool');
    const bogus = await draw(lc, { scope: 'option', activity_id: q.id, option_id: uuidv7(), count: 1 });
    expect(bogus.status).toBe(400);
  });

  it('scope=option can draw among the students who answered "Other" (T-QST-13), live and after settle', async () => {
    const lc = await liveCourse(3);
    const [s0, s1, s2] = lc.students as [TestUser, TestUser, TestUser];
    const q = await createQuestion(lc, {}, { allow_other: true });
    await playQuestion(lc, q);
    const item = q.items[0]?.id ?? '';
    const other = (s: TestUser, text: string) => answer(s, q, { other: text } as unknown as { text: string });
    expect((await other(s0, 'mine')).status).toBe(200);
    expect((await answer(s1, q, { options: [opt(q, 'A')] })).status).toBe(200);
    expect((await other(s2, 'also mine')).status).toBe(200);

    const live = await (await draw(lc, { scope: 'option', activity_id: q.id, other_item_id: item, count: 10 })).json<DrawResult>();
    expect(live).toMatchObject({ scope: 'option', option_id: null, other_item_id: item, pool_size: 2 });
    expect(live.users.map((u) => u.user_id).sort()).toEqual([s0.id, s2.id].sort());

    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    const d1 = await (await draw(lc, { scope: 'option', activity_id: q.id, other_item_id: item, count: 10 })).json<DrawResult>();
    expect(d1.users.map((u) => u.user_id).sort()).toEqual([s0.id, s2.id].sort());

    // Exactly one of option_id / other_item_id; the item must offer "Other".
    expect((await draw(lc, { scope: 'option', activity_id: q.id, option_id: opt(q, 'A'), other_item_id: item, count: 1 })).status).toBe(
      400,
    );
    const plain = await createQuestion(lc);
    const unknown = await draw(lc, { scope: 'option', activity_id: plain.id, other_item_id: plain.items[0]?.id, count: 1 });
    expect((await unknown.json<{ error: { fields?: Record<string, string> } }>()).error.fields).toEqual({
      other_item_id: 'draw.validation.optionUnknown',
    });
  });

  it('scope=option validates option_id', async () => {
    const lc = await liveCourse(1);
    const a = await draw(lc, { scope: 'option', activity_id: uuidv7(), count: 1 });
    expect(a.status).toBe(400);
    const b = await draw(lc, { scope: 'answered', activity_id: uuidv7(), option_id: uuidv7(), count: 1 });
    expect(b.status).toBe(400);
  });

  it('the DO reports gone for an unknown live unit (Worker falls back to D1)', async () => {
    const lc = await liveCourse(1);
    const r = await lc.stub.draw({
      courseId: lc.cid,
      drawId: uuidv7(),
      scope: 'answered',
      activityId: uuidv7(),
      count: 1,
      students: [{ user_id: lc.students[0]?.id ?? '', display_name: 'x', seat_no: 1 }],
      groups: [],
      answeredLive: true,
    });
    expect(r).toEqual({ ok: true, value: { gone: true } });
  });

  it('scope=answered rejects anonymous activities, unplayed ones and other courses’ activities', async () => {
    const lc = await liveCourse(2);
    const anon = await createQuestion(lc, { anonymous: true });
    await playQuestion(lc, anon);
    const [first] = lc.students;
    if (first) await answer(first, anon, { options: [opt(anon, 'A')] });
    const a = await draw(lc, { scope: 'answered', activity_id: anon.id, count: 1 });
    expect(a.status).toBe(409);
    expect(await errCode(a)).toBe('draw.errAnonymous');

    const ready = await createQuestion(lc);
    const r = await draw(lc, { scope: 'answered', activity_id: ready.id, count: 1 });
    expect(await errCode(r)).toBe('draw.errEmptyPool');

    const other = await liveCourse(1);
    const foreign = await createQuestion(other);
    expect((await draw(lc, { scope: 'answered', activity_id: foreign.id, count: 1 })).status).toBe(404);
  });

  it('validates the body with i18n keys', async () => {
    const lc = await liveCourse(1);
    const cases: [Record<string, unknown>, Record<string, string>][] = [
      [{ scope: 'answered', count: 1 }, { activity_id: 'draw.validation.activityRequired' }],
      [{ scope: 'all', activity_id: uuidv7(), count: 1 }, { activity_id: 'draw.validation.activityNotAllowed' }],
      [{ scope: 'all', count: 11 }, { count: 'draw.validation.countRange' }],
      [{ scope: 'all', count: 0 }, { count: 'draw.validation.countRange' }],
      [{ scope: 'class', count: 1 }, { scope: 'draw.validation.scope' }],
    ];
    for (const [body, fields] of cases) {
      const res = await draw(lc, body);
      expect(res.status).toBe(400);
      expect(await res.json()).toMatchObject({ error: { code: 'common.errValidation', fields } });
    }
  });

  it('students cannot draw', async () => {
    const lc = await liveCourse(1);
    const res = await draw(lc, { scope: 'all', count: 1 }, await bearer(lc.students[0] ?? { id: '' }));
    expect(res.status).toBe(403);
  });
});
