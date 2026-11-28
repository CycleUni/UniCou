/**
 * Group answering (T-QST-09, S-LIVE-08; SDD §10.4 rule 4, D-14, D-05): the group snapshot taken at play
 * time decides who answers for `g:<group>`; any member answers once for the group, every member sees the
 * group's answer, stats count groups, and group respondent keys survive a DO restart and the D1 settle.
 */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { unwrap } from '../../src/services/live/liveClient';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  answer,
  connect,
  createQuestion,
  d1Activity,
  drainAlarms,
  evictDurableObject,
  liveCourse,
  opt,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';

interface Group {
  id: string;
  name: string;
}

async function makeGroup(lc: LiveCourse, members: TestUser[]): Promise<Group> {
  const res = await call('POST', `/courses/${lc.cid}/groups`, { body: { user_ids: members.map((m) => m.id) }, headers: lc.staffHeaders });
  if (res.status !== 201) throw new Error(`group failed ${res.status} ${await res.text()}`);
  return res.json<Group>();
}

/** 5 students: G1 = s0+s1, G2 = s2+s3, s4 in no group. */
async function setup() {
  const lc = await liveCourse(5);
  const s = (i: number) => lc.students[i] as TestUser;
  const g1 = await makeGroup(lc, [s(0), s(1)]);
  const g2 = await makeGroup(lc, [s(2), s(3)]);
  return { lc, s, g1, g2 };
}

async function evict(lc: LiveCourse) {
  try {
    await evictDurableObject(lc.stub);
  } catch {
    // not running — equivalent to evicted
  }
}

async function mine(student: TestUser, q: Question) {
  const res = await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(student) });
  expect(res.status).toBe(200);
  return res.json<{
    source: string;
    answer_mode: string;
    group: { group_id: string; group_name: string } | null;
    results: { item_id: string; answer: unknown; rev: number; submitted_by_me: boolean }[];
  }>();
}

describe('group answering (T-QST-09, S-LIVE-08)', () => {
  it('snapshots groups at play, one answer per group, members see it, restart and settle keep g:<group>', async () => {
    const { lc, s, g1, g2 } = await setup();
    const q = await createQuestion(lc, { answer_mode: 'group' });
    expect(q).toMatchObject({ answer_mode: 'group' });
    await playQuestion(lc, q, { duration_sec: 60 });

    // D-14: the snapshot is in D1 with the open.
    const snap = await env.UNICOU_DB.prepare(`SELECT group_id, user_id FROM activity_group_snapshots WHERE activity_id = ? AND run_no = 1`)
      .bind(q.id)
      .all<{ group_id: string; user_id: string }>();
    expect(snap.results).toHaveLength(4);

    // Later roster changes do not affect the played run: s4 joins G1 now, still cannot answer.
    await call('PUT', `/groups/${g1.id}/members`, { body: { user_ids: [s(0).id, s(1).id, s(4).id] }, headers: lc.staffHeaders });

    const first = await answer(s(0), q, { options: [opt(q, 'B')] });
    expect(first.status).toBe(200);
    expect(await first.json()).toMatchObject({ rev: 1, group_id: g1.id });
    // Same group, other member: one answer per group.
    expect(await errCode(await answer(s(1), q, { options: [opt(q, 'A')] }))).toBe('live.errAlreadyAnswered');
    expect(await errCode(await answer(s(4), q, { options: [opt(q, 'A')] }))).toBe('live.errNoGroup');
    expect((await answer(s(2), q, { options: [opt(q, 'A')] })).status).toBe(200);

    // The student activity view names the student's group.
    const view = await (await call('GET', `/activities/${q.id}`, { headers: await bearer(s(1)) })).json<Record<string, unknown>>();
    expect(view).toMatchObject({ answer_mode: 'group', my_group: { group_id: g1.id, group_name: g1.name } });
    const none = await (await call('GET', `/activities/${q.id}`, { headers: await bearer(s(4)) })).json<Record<string, unknown>>();
    expect(none.my_group).toBeNull();

    // A teammate sees the group's answer (live, from the DO).
    const m1 = await mine(s(1), q);
    expect(m1).toMatchObject({ source: 'live', answer_mode: 'group', group: { group_id: g1.id } });
    expect(m1.results).toEqual([expect.objectContaining({ answer: { options: [opt(q, 'B')] }, submitted_by_me: false })]);
    expect((await mine(s(0), q)).results[0]?.submitted_by_me).toBe(true);
    expect((await mine(s(4), q)).results).toEqual([]);

    // Stats count groups.
    const live = unwrap(await lc.stub.readActivity({ courseId: lc.cid, activityId: q.id, view: 'stats', includeUsers: true }));
    const stats = !live.gone && live.view === 'stats' ? live.stats : null;
    expect(stats).toMatchObject({ answered_count: 2, roster_count: 2 });
    expect(stats?.items[0]?.answered_group_ids?.sort()).toEqual([g1.id, g2.id].sort());
    expect(stats?.items[0]?.answered_user_ids).toBeUndefined();

    // DO restart: rows are durable, the group key still resolves.
    await evict(lc);
    expect(await errCode(await answer(s(1), q, { options: [opt(q, 'A')] }))).toBe('live.errAlreadyAnswered');
    expect((await mine(s(1), q)).results).toHaveLength(1);

    await drainAlarms(lc.stub); // timer → closing → flushing → closed
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', response_count: 2, submission_count: 2 });
    const rows = await env.UNICOU_DB.prepare(
      `SELECT r.respondent_key, r.group_id, r.user_id, s.group_id AS sub_group FROM responses r JOIN submissions s ON s.id = r.submission_id WHERE r.activity_id = ? ORDER BY r.respondent_key`,
    )
      .bind(q.id)
      .all<{ respondent_key: string; group_id: string; user_id: string; sub_group: string }>();
    expect(rows.results.map((r) => r.respondent_key).sort()).toEqual([`g:${g1.id}`, `g:${g2.id}`].sort());
    expect(rows.results.every((r) => r.group_id === r.sub_group && r.respondent_key === `g:${r.group_id}`)).toBe(true);

    // D1 path: teammate's view, stats, staff list with the group named.
    const d1Mine = await mine(s(1), q);
    expect(d1Mine).toMatchObject({ source: 'd1', group: { group_id: g1.id } });
    expect(d1Mine.results).toHaveLength(1);
    const st = await (
      await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders })
    ).json<{
      source: string;
      stats: { answered_count: number; roster_count: number; items: { answered_group_ids?: string[] }[] };
    }>();
    expect(st).toMatchObject({ source: 'd1', stats: { answered_count: 2, roster_count: 2 } });
    expect(st.stats.items[0]?.answered_group_ids).toHaveLength(2);
    const list = await (
      await call('GET', `/activities/${q.id}/responses`, { headers: lc.staffHeaders })
    ).json<{
      answer_mode: string;
      results: { user_id: string; group_id: string; group_name: string }[];
    }>();
    expect(list.answer_mode).toBe('group');
    expect(list.results.find((r) => r.group_id === g1.id)).toMatchObject({ user_id: s(0).id, group_name: g1.name });

    // Course statistics credit every member of the answering group (not only the sender).
    const students = await (
      await call('GET', `/courses/${lc.cid}/stats/students`, { headers: lc.staffHeaders })
    ).json<{
      results: { user_id: string; answered: number }[];
    }>();
    const answered = Object.fromEntries(students.results.map((r) => [r.user_id, r.answered]));
    expect([answered[s(0).id], answered[s(1).id], answered[s(2).id], answered[s(3).id], answered[s(4).id]]).toEqual([1, 1, 1, 1, 0]);

    // Review page: groups as respondents.
    const review = await (
      await call('GET', `/activities/${q.id}/review`, { headers: lc.staffHeaders })
    ).json<{
      respondent_count: number;
      group_count: number;
      groups: { group_id: string; answered: boolean }[];
      students: { user_id: string; group_id: string | null; answered: boolean }[];
    }>();
    expect(review).toMatchObject({ respondent_count: 2, group_count: 2 });
    expect(review.students.find((x) => x.user_id === s(1).id)).toMatchObject({ group_id: g1.id, answered: true });
    expect(review.students.find((x) => x.user_id === s(4).id)).toMatchObject({ group_id: null, answered: false });
  });

  it('re-opening a closed run keeps its snapshot; with allow_revise any member overwrites the group answer', async () => {
    const { lc, s, g1 } = await setup();
    const q = await createQuestion(lc, { answer_mode: 'group' });
    await playQuestion(lc, q, { duration_sec: 30 });
    expect((await answer(s(0), q, { options: [opt(q, 'A')] })).status).toBe(200);
    await drainAlarms(lc.stub);
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', response_count: 1 });

    // Groups change after the run: s4 joins G1. A re-open of the same run keeps the old snapshot.
    await call('PUT', `/groups/${g1.id}/members`, { body: { user_ids: [s(0).id, s(1).id, s(4).id] }, headers: lc.staffHeaders });
    await playQuestion(lc, q, { duration_sec: 30, allow_revise: true });
    expect(await errCode(await answer(s(4), q, { options: [opt(q, 'B')] }))).toBe('live.errNoGroup');
    const rev = await answer(s(1), q, { options: [opt(q, 'B')] });
    expect(await rev.json()).toMatchObject({ rev: 2, group_id: g1.id });

    await evict(lc);
    await drainAlarms(lc.stub);
    const row = await env.UNICOU_DB.prepare(`SELECT respondent_key, user_id, rev, answer_json FROM responses WHERE activity_id = ?`)
      .bind(q.id)
      .first<{ respondent_key: string; user_id: string; rev: number; answer_json: string }>();
    expect(row).toMatchObject({
      respondent_key: `g:${g1.id}`,
      user_id: s(1).id,
      rev: 2,
      answer_json: JSON.stringify({ options: [opt(q, 'B')] }),
    });
    const snapRows = await env.UNICOU_DB.prepare(`SELECT COUNT(*) AS n FROM activity_group_snapshots WHERE activity_id = ?`)
      .bind(q.id)
      .first<{ n: number }>();
    expect(snapRows?.n).toBe(4);

    // Reset = a new run, which takes a fresh snapshot (s4 now in G1).
    expect((await call('POST', `/activities/${q.id}/reset`, { headers: lc.staffHeaders })).status).toBe(200);
    await playQuestion(lc, q, { duration_sec: 30 });
    expect((await answer(s(4), q, { options: [opt(q, 'B')] })).status).toBe(200);
  });

  it('pushes answer.accepted to every group member and shows the group in the snapshot', async () => {
    const { lc, s, g1 } = await setup();
    const q = await createQuestion(lc, { answer_mode: 'group' });
    await playQuestion(lc, q);
    const { socket } = await connect(lc, s(1));
    if (socket === null) throw new Error('no socket');
    socket.send('hello', { last_seq: -1 });
    const snapshot = await socket.next('snapshot');
    const act = (snapshot.data.activities as Record<string, unknown>[])[0];
    expect(act).toMatchObject({ answer_mode: 'group', group: { group_id: g1.id, group_name: g1.name }, mine: [] });

    expect((await answer(s(0), q, { options: [opt(q, 'C')] })).status).toBe(200);
    const ev = await socket.next('answer.accepted');
    expect(ev.data).toMatchObject({ activity_id: q.id, rev: 1, group_id: g1.id });
    socket.ws.close(1000);
  });

  it('question sets: one whole submission per group', async () => {
    const { lc, s, g2 } = await setup();
    const res = await call('POST', `/courses/${lc.cid}/activities`, {
      body: {
        kind: 'set',
        title: 'Set',
        answer_mode: 'group',
        items: [
          { type: 'single', prompt: 'a', options: [{ label: 'X', is_correct: true }, { label: 'Y' }] },
          { type: 'text', prompt: 'b' },
        ],
      },
      headers: lc.staffHeaders,
    });
    const set = await res.json<Question>();
    await playQuestion(lc, set, { duration_sec: 60 });
    const x = set.items[0]?.options[0]?.id ?? '';
    const body = {
      answers: [
        { item_id: set.items[0]?.id, answer: { options: [x] } },
        { item_id: set.items[1]?.id, answer: { text: 'hi' } },
      ],
    };
    const sub = await call('POST', `/activities/${set.id}/submission`, {
      body,
      headers: { ...(await bearer(s(3))), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(sub.status).toBe(200);
    expect(await sub.json()).toMatchObject({ rev: 1, group_id: g2.id });
    const again = await call('POST', `/activities/${set.id}/submission`, {
      body,
      headers: { ...(await bearer(s(2))), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(await errCode(again)).toBe('live.errAlreadyAnswered');
    const lone = await call('POST', `/activities/${set.id}/submission`, {
      body,
      headers: { ...(await bearer(s(4))), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(await errCode(lone)).toBe('live.errNoGroup');
    expect((await mine(s(2), set)).results).toHaveLength(2);

    await evict(lc);
    await drainAlarms(lc.stub);
    expect(await d1Activity(set.id)).toMatchObject({ status: 'closed', response_count: 2, submission_count: 1 });
    const subRow = await env.UNICOU_DB.prepare(`SELECT respondent_key, group_id FROM submissions WHERE activity_id = ?`)
      .bind(set.id)
      .first<{ respondent_key: string; group_id: string }>();
    expect(subRow).toEqual({ respondent_key: `g:${g2.id}`, group_id: g2.id });
  });

  it('anonymous group activities never reveal who or which group answered (D-05)', async () => {
    const { lc, s } = await setup();
    const q = await createQuestion(lc, { answer_mode: 'group', anonymous: true });
    await playQuestion(lc, q, { duration_sec: 30 });
    expect((await answer(s(0), q, { options: [opt(q, 'B')] })).status).toBe(200);
    const live = unwrap(await lc.stub.readActivity({ courseId: lc.cid, activityId: q.id, view: 'stats', includeUsers: true }));
    const item = !live.gone && live.view === 'stats' ? live.stats.items[0] : undefined;
    expect(item?.answered_group_ids).toBeUndefined();
    expect(item?.answered_user_ids).toBeUndefined();
    await drainAlarms(lc.stub);
    const list = await (
      await call('GET', `/activities/${q.id}/responses`, { headers: lc.staffHeaders })
    ).json<{
      results: Record<string, unknown>[];
    }>();
    expect(list.results).toHaveLength(1);
    for (const k of ['user_id', 'display_name', 'group_id', 'group_name']) expect(list.results[0]).not.toHaveProperty(k);
    // The teammate still sees the group's answer, but not who sent it.
    const m = await mine(s(1), q);
    expect(m.results).toHaveLength(1);
    expect(m.results[0]).not.toHaveProperty('user_id');
  });

  it('a group activity cannot be played without any group', async () => {
    const lc = await liveCourse(2);
    const q = await createQuestion(lc, { answer_mode: 'group' });
    const res = await call('POST', `/activities/${q.id}/open`, { headers: lc.staffHeaders });
    expect(res.status).toBe(400);
    expect((await res.json<{ error: { fields: Record<string, string> } }>()).error.fields).toEqual({
      answer_mode: 'activities.validation.noGroups',
    });
    const quick = await call('POST', `/courses/${lc.cid}/quick`, { body: { answer_mode: 'group' }, headers: lc.staffHeaders });
    expect(quick.status).toBe(400);
  });

  it('an adopted unit (DO storage lost) rebuilds the group snapshot from D1', async () => {
    const { lc, s, g2 } = await setup();
    const q = await createQuestion(lc, { answer_mode: 'group' });
    await playQuestion(lc, q, { duration_sec: 60 });
    await runInDurableObject(lc.stub, (_i, state) => {
      state.storage.sql.exec(`DELETE FROM live_units WHERE unit_id = ?`, q.id);
    });
    unwrap(await lc.stub.settle({ courseId: lc.cid, unitId: q.id, kind: 'activity' }));
    const res = await answer(s(3), q, { options: [opt(q, 'B')] });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ group_id: g2.id });
    expect(await errCode(await answer(s(4), q, { options: [opt(q, 'B')] }))).toBe('live.errNoGroup');
  });
});

describe('draws over group answers (T-INT-03 × S-LIVE-08)', () => {
  it('scope=option / answered cover every member of the answering group, live and after settle', async () => {
    const { lc, s, g1, g2 } = await setup();
    const q = await createQuestion(lc, { answer_mode: 'group' });
    await playQuestion(lc, q, { duration_sec: 60 });
    // s1 answers A for G1, s2 answers B for G2; s4 has no group and cannot answer.
    expect((await answer(s(1), q, { options: [opt(q, 'A')] })).status).toBe(200);
    expect((await answer(s(2), q, { options: [opt(q, 'B')] })).status).toBe(200);
    const draw = (body: Record<string, unknown>) => call('POST', `/courses/${lc.cid}/draws`, { body, headers: lc.staffHeaders });
    const ids = async (body: Record<string, unknown>) => {
      const res = await draw({ count: 10, activity_id: q.id, ...body });
      const out = await res.json<{ users: { user_id: string }[] }>();
      return out.users.map((u) => u.user_id).sort();
    };

    const liveA = await ids({ scope: 'option', option_id: opt(q, 'A') });
    expect(liveA).toEqual([s(0).id, s(1).id].sort());
    expect(await ids({ scope: 'answered' })).toEqual([s(0).id, s(1).id, s(2).id, s(3).id].sort());

    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    expect((await d1Activity(q.id))?.status).toBe('closed');
    expect(await ids({ scope: 'option', option_id: opt(q, 'B') })).toEqual([s(2).id, s(3).id].sort());
    expect(await ids({ scope: 'answered' })).toEqual([s(0).id, s(1).id, s(2).id, s(3).id].sort());
    expect(g1.id).not.toBe(g2.id);
  });
});
