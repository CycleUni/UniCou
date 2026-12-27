import { d1 } from '../pg';
/* eslint-disable @typescript-eslint/no-unsafe-assignment -- vitest asymmetric matchers (expect.any) are typed `any` */
/**
 * Peer review in the CourseLive DO (M5-B07; T-PEER-03, S-PEER-01/02; SDD §9.4, §10.3): `peer.targets`
 * pushes, the WS snapshot, durability across a DO restart, settle to D1 (incl. a failed flush), re-open
 * hydration and reset into a new run.
 */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { POLICY } from '../../src/lib/policy';
import { bearer, type TestUser } from '../helpers/fixtures';
import {
  clock,
  connect,
  drainAlarms,
  evictDurableObject,
  failD1,
  healD1,
  hello,
  liveCourse,
  unitPhase,
  type LiveCourse,
} from '../helpers/live';

interface Group {
  id: string;
  name: string;
}
interface Peer {
  id: string;
  rev: number;
  peer: { mode: string; criteria: { id: string }[] };
}

async function makeGroup(lc: LiveCourse, members: TestUser[]): Promise<Group> {
  const res = await call('POST', `/courses/${lc.cid}/groups`, { body: { user_ids: members.map((m) => m.id) }, headers: lc.staffHeaders });
  if (res.status !== 201) throw new Error(`group failed ${res.status} ${await res.text()}`);
  return res.json<Group>();
}

async function createPeer(lc: LiveCourse, mode: 'inter' | 'intra'): Promise<Peer> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: {
      kind: 'peer',
      title: 'P',
      peer: {
        mode,
        criteria: [
          { name: '內容', max_score: 10 },
          { name: '表達', max_score: 5 },
        ],
      },
    },
    headers: lc.staffHeaders,
  });
  if (res.status !== 201) throw new Error(`create failed ${res.status} ${await res.text()}`);
  return res.json<Peer>();
}

async function open(lc: LiveCourse, a: Peer, body: Record<string, unknown> = {}) {
  const res = await call('POST', `/activities/${a.id}/open`, { body, headers: lc.staffHeaders });
  if (res.status !== 200) throw new Error(`open failed ${res.status} ${await res.text()}`);
}

const setTargets = (lc: LiveCourse, a: Peer, ids: string[]) =>
  call('PUT', `/activities/${a.id}/peer/targets`, { body: { group_ids: ids }, headers: lc.staffHeaders });

const sc = (a: Peer, x: number, y: number) => [
  { criterion_id: a.peer.criteria[0]?.id ?? '', score: x },
  { criterion_id: a.peer.criteria[1]?.id ?? '', score: y },
];

async function review(u: TestUser, a: Peer, target: Record<string, string>, x: number, y: number) {
  return call('POST', `/activities/${a.id}/peer-reviews`, {
    body: { ...target, scores: sc(a, x, y) },
    headers: { ...(await bearer(u)), 'Idempotency-Key': crypto.randomUUID() },
  });
}

async function evict(lc: LiveCourse) {
  try {
    await evictDurableObject(lc.stub);
  } catch {
    // not running — equivalent to evicted
  }
}

const d1Peer = (id: string) =>
  d1
    .prepare(`SELECT status, response_count, submission_count, run_no FROM activities WHERE id = ?`)
    .bind(id)
    .first<{ status: string; response_count: number | null; submission_count: number | null; run_no: number }>();

/** 5 students: G1 = s0+s1, G2 = s2+s3, s4 ungrouped. */
async function setup() {
  const lc = await liveCourse(5);
  const s = (i: number) => lc.students[i] as TestUser;
  const g1 = await makeGroup(lc, [s(0), s(1)]);
  const g2 = await makeGroup(lc, [s(2), s(3)]);
  return { lc, s, g1, g2 };
}

describe('peer.targets (T-PEER-03; SDD §9.4)', () => {
  it('pushes the reviewable groups to everyone, only on change; snapshot carries the peer state', async () => {
    const { lc, s, g1, g2 } = await setup();
    const a = await createPeer(lc, 'inter');
    const { socket: student } = await connect(lc, s(2));
    const { socket: staff } = await connect(lc, lc.teacher);
    const { socket: other } = await connect(lc, s(2)); // the reviewer's second device
    for (const ws of [student, staff, other]) {
      ws?.send('hello', {});
      await ws?.next('snapshot');
    }
    await open(lc, a);
    const opened = await student?.next('activity.opened');
    expect(opened?.data).toMatchObject({
      activity_id: a.id,
      kind: 'peer',
      items: [],
      peer: {
        mode: 'inter',
        criteria: [
          { name: '內容', max_score: 10 },
          { name: '表達', max_score: 5 },
        ],
        targets: [],
      },
    });

    expect((await setTargets(lc, a, [g1.id])).status).toBe(200);
    const ev = await student?.next('peer.targets');
    expect(ev?.data).toEqual({
      activity_id: a.id,
      run_no: 1,
      mode: 'inter',
      group_ids: [g1.id],
      targets: [{ group_id: g1.id, group_name: g1.name, opened_at: expect.any(Number) }],
    });
    expect((await staff?.next('peer.targets'))?.data).toMatchObject({ group_ids: [g1.id] });

    // Same set again: idempotent, no new event.
    await setTargets(lc, a, [g1.id]);
    // Switch to two groups at once; then to none.
    await setTargets(lc, a, [g2.id, g1.id]);
    expect((await student?.next('peer.targets'))?.data).toMatchObject({ group_ids: [g1.id, g2.id] });
    await setTargets(lc, a, [g1.id]);
    expect((await student?.next('peer.targets'))?.data).toMatchObject({ group_ids: [g1.id] });
    expect(student?.messages.filter((m) => m.type === 'peer.targets')).toHaveLength(3);

    // A review: the reviewer's other device learns the target is done (key only).
    expect((await review(s(2), a, { target_group_id: g1.id }, 8, 4)).status).toBe(200);
    expect((await other?.next('peer.reviewed'))?.data).toEqual({
      activity_id: a.id,
      target_key: `g:${g1.id}`,
      target_group_id: g1.id,
      target_user_id: null,
      rev: 1,
    });
    expect(staff?.messages.some((m) => m.type === 'peer.reviewed')).toBe(false);

    // Fresh snapshots.
    const { socket: late } = await connect(lc, s(2));
    late?.send('hello', {});
    const snap = (await late?.next('snapshot'))?.data as { activities: { activity_id: string; peer: Record<string, unknown> }[] };
    expect(snap.activities.find((x) => x.activity_id === a.id)?.peer).toEqual({
      mode: 'inter',
      criteria: expect.any(Array),
      targets: [{ group_id: g1.id, group_name: g1.name, opened_at: expect.any(Number) }],
      my_group: { group_id: g2.id, group_name: g2.name, user_ids: [s(2).id, s(3).id].sort() },
      reviewed: [`g:${g1.id}`],
    });
    const { socket: lateStaff } = await connect(lc, lc.teacher);
    lateStaff?.send('hello', {});
    const staffSnap = (await lateStaff?.next('snapshot'))?.data as { activities: { activity_id: string; peer: Record<string, unknown> }[] };
    expect(staffSnap.activities.find((x) => x.activity_id === a.id)?.peer).toEqual({
      mode: 'inter',
      criteria: expect.any(Array),
      targets: expect.any(Array),
      reviewer_count: 1,
    });
    for (const ws of [student, staff, other, late, lateStaff]) ws?.ws.close(1000);
  });

  it('targets and reviews survive a DO restart; settle flushes them; peer is not closed by class end', async () => {
    const { lc, s, g1, g2 } = await setup();
    const a = await createPeer(lc, 'inter');
    await open(lc, a, { duration_sec: 120 });
    await setTargets(lc, a, [g1.id]);
    expect((await review(s(2), a, { target_group_id: g1.id }, 8, 4)).status).toBe(200);

    // Ending the class does not close a peer activity (SDD §10.3.2).
    expect((await call('POST', `/courses/${lc.cid}/class-sessions/current/end`, { headers: lc.staffHeaders })).status).toBe(200);
    expect(await unitPhase(lc.stub, a.id)).toBe('open');

    await evict(lc);
    expect(await errCode(await review(s(2), a, { target_group_id: g1.id }, 1, 1))).toBe('live.errAlreadyAnswered');
    expect(await errCode(await review(s(4), a, { target_group_id: g2.id }, 1, 1))).toBe('peer.errNotTarget');
    expect((await review(s(4), a, { target_group_id: g1.id }, 6, 2)).status).toBe(200);
    await setTargets(lc, a, [g2.id]);
    expect((await review(s(0), a, { target_group_id: g2.id }, 10, 5)).status).toBe(200);

    // Timer → closing → flushing → closed. One flush attempt fails first (D1 down), then heals.
    failD1((_op, sql) => /insert into "peer_reviews"/i.test(sql));
    await drainAlarms(lc.stub, { max: 6 });
    expect((await d1Peer(a.id))?.status).not.toBe('closed');
    healD1();
    await evict(lc);
    await drainAlarms(lc.stub);
    expect(await d1Peer(a.id)).toEqual({ status: 'closed', response_count: 6, submission_count: 3, run_no: 1 });
    const rows = await d1
      .prepare(`SELECT COUNT(*) AS n, SUM(rev) AS r FROM peer_reviews WHERE activity_id = ? AND run_no = 1`)
      .bind(a.id)
      .first<{ n: number; r: number }>();
    expect(rows).toEqual({ n: 6, r: 6 });
    const hist = await d1
      .prepare(`SELECT group_id, closed_at FROM peer_targets WHERE activity_id = ? ORDER BY opened_at`)
      .bind(a.id)
      .all<{ group_id: string; closed_at: number | null }>();
    expect(hist.results.map((h) => h.group_id)).toEqual([g1.id, g2.id]);
    expect(hist.results.every((h) => h.closed_at !== null)).toBe(true);
    // After settle a late review is refused.
    expect(await errCode(await review(s(1), a, { target_group_id: g2.id }, 5, 5))).toBe('live.errClosed');
  });

  it('D1 outage: the reviews wait through flush_failed and a restart, and each arrives as it was given', async () => {
    const { lc, s, g1, g2 } = await setup();
    const a = await createPeer(lc, 'inter');
    await open(lc, a);
    await setTargets(lc, a, [g1.id, g2.id]);
    const given = [
      [s(0), g2, 7, 1],
      [s(2), g1, 8, 4],
      [s(4), g1, 6, 2],
      [s(4), g2, 1, 5],
    ] as const;
    for (const [who, target, x, y] of given) expect((await review(who, a, { target_group_id: target.id }, x, y)).status).toBe(200);
    expect((await call('POST', `/activities/${a.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    failD1((_op, sql) => /insert into "peer_reviews"/i.test(sql));
    await drainAlarms(lc.stub, { until: clock() + POLICY.LIVE_FLUSH_FAILED_AFTER * 2 });
    expect(await unitPhase(lc.stub, a.id)).toBe('flush_failed');
    const stored = async () => {
      const { results } = await d1
        .prepare(`SELECT reviewer_id AS r, target_group_id AS g, criterion_id AS c, score, rev FROM peer_reviews WHERE activity_id = ?`)
        .bind(a.id)
        .all<{ r: string; g: string; c: string; score: number; rev: number }>();
      return results.map((x) => [x.r, x.g, x.c, x.score, x.rev].join(' ')).sort();
    };
    expect(await stored()).toEqual([]);
    await evict(lc);
    healD1();
    await drainAlarms(lc.stub);
    expect(await d1Peer(a.id)).toEqual({ status: 'closed', response_count: 8, submission_count: 3, run_no: 1 });
    const expected = given.flatMap(([who, target, x, y]) =>
      sc(a, x, y).map((v) => [who.id, target.id, v.criterion_id, v.score, 1].join(' ')),
    );
    expect(await stored()).toEqual(expected.sort());
  });

  it('re-open hydrates the run’s reviews (revise bumps rev); intra re-open opens every group; reset starts a new run', async () => {
    const { lc, s, g1, g2 } = await setup();
    const a = await createPeer(lc, 'intra');
    await open(lc, a, { duration_sec: 30 });
    expect((await review(s(0), a, { target_user_id: s(1).id }, 4, 2)).status).toBe(200);
    expect((await review(s(2), a, { target_user_id: s(3).id }, 7, 3)).status).toBe(200);
    await drainAlarms(lc.stub);
    expect(await d1Peer(a.id)).toMatchObject({ status: 'closed', response_count: 4, submission_count: 2 });

    // Re-open with revising: the earlier review is there (hydrated), a revision raises its rev.
    const { socket } = await connect(lc, s(0));
    await hello(socket);
    await open(lc, a, { duration_sec: 30, allow_revise: true });
    const opened = await socket?.next('activity.opened');
    expect((opened?.data as { peer: { targets: { group_id: string }[] } }).peer.targets.map((t) => t.group_id).sort()).toEqual(
      [g1.id, g2.id].sort(),
    );
    const rev = await review(s(0), a, { target_user_id: s(1).id }, 9, 5);
    expect(await rev.json()).toMatchObject({ rev: 2 });
    await drainAlarms(lc.stub);
    expect(await d1Peer(a.id)).toMatchObject({ status: 'closed', response_count: 4, submission_count: 2 });
    const r = await d1
      .prepare(`SELECT score, rev FROM peer_reviews WHERE activity_id = ? AND reviewer_id = ? ORDER BY score`)
      .bind(a.id, s(0).id)
      .all<{ score: number; rev: number }>();
    expect(r.results).toEqual([
      { score: 5, rev: 2 },
      { score: 9, rev: 2 },
    ]);
    socket?.ws.close(1000);

    // Reset: run 2 starts empty; run 1 rows stay.
    expect((await call('POST', `/activities/${a.id}/reset`, { headers: lc.staffHeaders })).status).toBe(200);
    await open(lc, a, { duration_sec: 30 });
    expect((await review(s(0), a, { target_user_id: s(1).id }, 1, 1)).status).toBe(200);
    await drainAlarms(lc.stub);
    expect(await d1Peer(a.id)).toMatchObject({ status: 'closed', run_no: 2, response_count: 2, submission_count: 1 });
    const runs = await d1
      .prepare(`SELECT run_no, COUNT(*) AS n FROM peer_reviews WHERE activity_id = ? GROUP BY run_no ORDER BY run_no`)
      .bind(a.id)
      .all<{ run_no: number; n: number }>();
    expect(runs.results).toEqual([
      { run_no: 1, n: 4 },
      { run_no: 2, n: 2 },
    ]);
    const res = await (
      await call('GET', `/activities/${a.id}/peer/results`, { headers: lc.staffHeaders })
    ).json<{
      run_no: number;
      reviewer_count: number;
    }>();
    expect(res).toMatchObject({ run_no: 2, reviewer_count: 1 });
  });

  it('adopts a live peer unit whose DO copy was lost (sweeper path) and settles it', async () => {
    const { lc, s, g1 } = await setup();
    const a = await createPeer(lc, 'inter');
    await open(lc, a);
    await setTargets(lc, a, [g1.id]);
    // Storage loss: drop the local unit; D1 still says open.
    const { runInDurableObject } = await import('cloudflare:test');
    await runInDurableObject(lc.stub, (_i, state) => {
      state.storage.sql.exec(`DELETE FROM live_units WHERE unit_id = ?`, a.id);
      state.storage.sql.exec(`DELETE FROM live_peer_targets WHERE activity_id = ?`, a.id);
    });
    const { unwrap } = await import('../../src/services/live/liveClient');
    unwrap(await lc.stub.settle({ courseId: lc.cid, unitId: a.id, kind: 'activity' }));
    // Adopted with its criteria and groups: still open, targets reset (teacher re-selects).
    expect(await errCode(await review(s(2), a, { target_group_id: g1.id }, 5, 5))).toBe('peer.errNotTarget');
    await setTargets(lc, a, [g1.id]);
    expect((await review(s(2), a, { target_group_id: g1.id }, 5, 5)).status).toBe(200);
    await call('POST', `/activities/${a.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    expect(await d1Peer(a.id)).toMatchObject({ status: 'closed', response_count: 2, submission_count: 1 });
  });
});
