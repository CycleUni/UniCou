import { d1 } from '../pg';
/* eslint-disable @typescript-eslint/no-unsafe-assignment -- vitest asymmetric matchers (expect.any) are typed `any` */
/**
 * Peer review over HTTP (M5-B07; T-PEER-01～04, S-PEER-01～02, D-01): definition (criteria, scale, mode),
 * presenting groups, inter / intra reviews with their rules, idempotency, results (live and after settle).
 */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { connect, drainAlarms, liveCourse, type LiveCourse } from '../helpers/live';

interface Group {
  id: string;
  name: string;
}
interface PeerActivity {
  id: string;
  kind: string;
  status: string;
  rev: number;
  items: unknown[];
  peer: {
    mode: string;
    criteria: {
      id: string;
      name: string;
      max_score: number;
      descriptions: string[] | null;
      rating_enabled: boolean;
      comment_enabled: boolean;
    }[];
  };
}

async function makeGroup(lc: LiveCourse, members: TestUser[]): Promise<Group> {
  const res = await call('POST', `/courses/${lc.cid}/groups`, { body: { user_ids: members.map((m) => m.id) }, headers: lc.staffHeaders });
  if (res.status !== 201) throw new Error(`group failed ${res.status} ${await res.text()}`);
  return res.json<Group>();
}

const CRITERIA = [
  { name: '內容', max_score: 10, descriptions: ['差', '普通'] },
  { name: '台風', max_score: 5, comment_enabled: false },
  { name: '建議', rating_enabled: false },
];

async function createPeer(lc: LiveCourse, mode: 'inter' | 'intra', over: Record<string, unknown> = {}): Promise<PeerActivity> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'peer', title: '期末報告互評', peer: { mode, criteria: CRITERIA }, ...over },
    headers: lc.staffHeaders,
  });
  if (res.status !== 201) throw new Error(`create peer failed ${res.status} ${await res.text()}`);
  return res.json<PeerActivity>();
}

async function open(lc: LiveCourse, a: { id: string }, body: Record<string, unknown> = {}) {
  return call('POST', `/activities/${a.id}/open`, { body, headers: lc.staffHeaders });
}

async function targets(lc: LiveCourse, a: { id: string }, groupIds: string[]) {
  return call('PUT', `/activities/${a.id}/peer/targets`, { body: { group_ids: groupIds }, headers: lc.staffHeaders });
}

/** Full score set for the three criteria (content, delivery, comment-only). */
function scores(a: PeerActivity, content: number, delivery: number, comment: string | null = null): Record<string, unknown>[] {
  const [c0, c1, c2] = a.peer.criteria;
  return [
    { criterion_id: c0?.id ?? '', score: content, comment },
    { criterion_id: c1?.id ?? '', score: delivery },
    { criterion_id: c2?.id ?? '', comment },
  ];
}

async function review(student: TestUser, a: { id: string }, body: Record<string, unknown>, key: string = crypto.randomUUID()) {
  return call('POST', `/activities/${a.id}/peer-reviews`, { body, headers: { ...(await bearer(student)), 'Idempotency-Key': key } });
}

async function results(lc: LiveCourse, a: { id: string }, query = '') {
  const res = await call('GET', `/activities/${a.id}/peer/results${query}`, { headers: lc.staffHeaders });
  expect(res.status, await res.clone().text()).toBe(200);
  return res.json<{
    source: string;
    phase: string;
    mode: string;
    reviewer_count: number;
    current_targets: { group_id: string }[];
    targets: {
      target_type: string;
      group_id: string;
      user_id?: string;
      display_name?: string | null;
      rank: number | null;
      reviewer_count: number;
      total_avg: number | null;
      criteria: { criterion_id: string; avg: number | null; count: number; distribution: number[] }[];
      comments: { criterion_id: string; comment: string; reviewer_id?: string; reviewer_name?: string | null }[];
    }[];
  }>();
}

/** 6 students: G1 = s0+s1, G2 = s2+s3, G3 = s4, s5 in no group. */
async function setup() {
  const lc = await liveCourse(6);
  const s = (i: number) => lc.students[i] as TestUser;
  const g1 = await makeGroup(lc, [s(0), s(1)]);
  const g2 = await makeGroup(lc, [s(2), s(3)]);
  const g3 = await makeGroup(lc, [s(4)]);
  return { lc, s, g1, g2, g3 };
}

describe('peer definition (T-PEER-01/02, D-01)', () => {
  it('creates a peer activity with criteria and scale; validation keys; update before play; duplicate', async () => {
    const lc = await liveCourse(1);
    const a = await createPeer(lc, 'inter');
    expect(a).toMatchObject({ kind: 'peer', status: 'ready', items: [], peer: { mode: 'inter' } });
    expect(a.peer.criteria).toEqual([
      { id: expect.any(String), name: '內容', max_score: 10, descriptions: ['差', '普通'], rating_enabled: true, comment_enabled: true },
      { id: expect.any(String), name: '台風', max_score: 5, descriptions: null, rating_enabled: true, comment_enabled: false },
      { id: expect.any(String), name: '建議', max_score: 10, descriptions: null, rating_enabled: false, comment_enabled: true },
    ]);
    expect(a.peer.criteria.map((c) => c.name)).toEqual(['內容', '台風', '建議']);

    const bad = async (body: Record<string, unknown>) => {
      const res = await call('POST', `/courses/${lc.cid}/activities`, { body: { kind: 'peer', ...body }, headers: lc.staffHeaders });
      expect(res.status).toBe(400);
      return (await res.json<{ error: { fields: Record<string, string> } }>()).error.fields;
    };
    expect(await bad({})).toMatchObject({ peer: 'peer.validation.settingsRequired' });
    expect(await bad({ peer: { criteria: [] } })).toMatchObject({ 'peer.criteria': 'peer.validation.criteriaRequired' });
    expect(await bad({ peer: { criteria: [{ name: 'x', max_score: 31 }] } })).toMatchObject({
      'peer.criteria.0.max_score': 'peer.validation.maxScoreRange',
    });
    expect(await bad({ peer: { criteria: [{ name: 'x', rating_enabled: false, comment_enabled: false }] } })).toMatchObject({
      'peer.criteria.0.rating_enabled': 'peer.validation.criterionEmpty',
    });
    expect(await bad({ peer: { criteria: [{ name: 'x', max_score: 2, descriptions: ['a', 'b', 'c'] }] } })).toMatchObject({
      'peer.criteria.0.descriptions': 'peer.validation.descriptionsTooMany',
    });
    expect(await bad({ peer: { mode: 'x', criteria: [{ name: 'x' }] } })).toMatchObject({ 'peer.mode': 'peer.validation.mode' });
    expect(await bad({ answer_mode: 'group', peer: { criteria: [{ name: 'x' }] } })).toMatchObject({
      answer_mode: 'peer.validation.individualOnly',
    });
    expect(await bad({ peer: { criteria: [{ name: 'x' }] }, items: [{ type: 'text', prompt: 'p' }] })).toMatchObject({
      items: 'peer.validation.noItems',
    });
    // Non-peer kinds keep their item rules and refuse peer settings.
    const q = await call('POST', `/courses/${lc.cid}/activities`, { body: { kind: 'question' }, headers: lc.staffHeaders });
    expect((await q.json<{ error: { fields: Record<string, string> } }>()).error.fields).toMatchObject({
      items: 'activities.validation.itemsRequired',
    });

    // Update before play replaces mode and criteria.
    const up = await call('PUT', `/activities/${a.id}`, {
      body: { rev: a.rev, peer: { mode: 'intra', criteria: [{ name: '合作', max_score: 30 }] } },
      headers: lc.staffHeaders,
    });
    expect(up.status, await up.clone().text()).toBe(200);
    const updated = await up.json<PeerActivity>();
    expect(updated.peer).toMatchObject({ mode: 'intra', criteria: [{ name: '合作', max_score: 30 }] });
    const n = await d1.prepare(`SELECT COUNT(*) AS n FROM peer_criteria WHERE activity_id = ?`).bind(a.id).first<{ n: number }>();
    expect(n?.n).toBe(1);

    // Items cannot be added to a peer activity; peer settings cannot go on a question.
    expect(
      await errCode(
        await call('PUT', `/activities/${a.id}`, {
          body: { rev: updated.rev, items: [{ type: 'text', prompt: 'p' }] },
          headers: lc.staffHeaders,
        }),
      ),
    ).toBe('common.errValidation');

    // Duplicate copies mode and criteria (new ids).
    const dup = await (await call('POST', `/activities/${a.id}/duplicate`, { headers: lc.staffHeaders })).json<PeerActivity>();
    expect(dup).toMatchObject({ kind: 'peer', peer: { mode: 'intra', criteria: [{ name: '合作', max_score: 30 }] } });
    expect(dup.peer.criteria[0]?.id).not.toBe(updated.peer.criteria[0]?.id);
  });

  it('needs groups to play, freezes criteria once played, copies criteria across courses', async () => {
    const { lc, s } = await setup();
    const empty = await liveCourse(1);
    const lonely = await createPeer(empty, 'inter');
    const res = await open(empty, lonely);
    expect(res.status).toBe(400);
    expect((await res.json<{ error: { fields: Record<string, string> } }>()).error.fields).toEqual({ peer: 'peer.validation.noGroups' });

    const a = await createPeer(lc, 'inter');
    expect((await open(lc, a)).status).toBe(200);
    expect(
      await errCode(
        await call('PUT', `/activities/${a.id}`, { body: { rev: a.rev, peer: { criteria: [{ name: 'x' }] } }, headers: lc.staffHeaders }),
      ),
    ).toBe('live.errNotEditable');
    // Students see the criteria (to rate) and their group with teammates.
    const view = await (await call('GET', `/activities/${a.id}`, { headers: await bearer(s(0)) })).json<Record<string, unknown>>();
    expect(view).toMatchObject({
      kind: 'peer',
      peer: { mode: 'inter', criteria: expect.any(Array), my_group: { group_name: expect.any(String), members: expect.any(Array) } },
    });
    expect((view.peer as { my_group: { members: { user_id: string }[] } }).my_group.members.map((m) => m.user_id).sort()).toEqual(
      [s(0).id, s(1).id].sort(),
    );
    const none = await (await call('GET', `/activities/${a.id}`, { headers: await bearer(s(5)) })).json<{ peer: { my_group: unknown } }>();
    expect(none.peer.my_group).toBeNull();

    const other = await liveCourse(0);
    const { addMember } = await import('../helpers/fixtures');
    await addMember(lc.cid, other.teacher, 'ta');
    const copy = await call('POST', `/courses/${other.cid}/copy-activities`, {
      body: { source_course_id: lc.cid, activity_ids: [a.id] },
      headers: other.staffHeaders,
    });
    expect(copy.status, await copy.clone().text()).toBe(201);
    const copied = await d1
      .prepare(
        `SELECT c.name, c.max_score, c.rating_enabled, c.comment_enabled FROM peer_criteria c JOIN activities a ON a.id = c.activity_id
        WHERE a.course_id = ? ORDER BY c.sort`,
      )
      .bind(other.cid)
      .all<{ name: string; max_score: number }>();
    expect(copied.results.map((r) => [r.name, r.max_score])).toEqual([
      ['內容', 10],
      ['台風', 5],
      ['建議', 10],
    ]);
  });
});

describe('inter-group review (T-PEER-03, S-PEER-01)', () => {
  it('only the presenting group, never one’s own; idempotent; switching; results live and after settle', async () => {
    const { lc, s, g1, g2, g3 } = await setup();
    const a = await createPeer(lc, 'inter');
    expect((await open(lc, a)).status).toBe(200);

    // Nothing presenting yet.
    expect(await errCode(await review(s(2), a, { target_group_id: g1.id, scores: scores(a, 8, 4) }))).toBe('peer.errNotTarget');
    const t1 = await targets(lc, a, [g1.id]);
    expect(t1.status).toBe(200);
    expect(await t1.json()).toEqual({
      activity_id: a.id,
      run_no: 1,
      mode: 'inter',
      group_ids: [g1.id],
      targets: [{ group_id: g1.id, group_name: g1.name, opened_at: expect.any(Number) }],
    });
    // Naturally idempotent.
    expect(await (await targets(lc, a, [g1.id])).json()).toMatchObject({ group_ids: [g1.id] });

    expect(await errCode(await review(s(0), a, { target_group_id: g1.id, scores: scores(a, 8, 4) }))).toBe('peer.errOwnGroup');
    // Wrong target type for the mode.
    expect(await errCode(await review(s(2), a, { target_user_id: s(0).id, scores: scores(a, 8, 4) }))).toBe('peer.errNotTarget');

    // Shape: D-01 range, every criterion, comment switch.
    const shape = async (sc: unknown[]) => {
      const res = await review(s(2), a, { target_group_id: g1.id, scores: sc });
      expect(res.status).toBe(400);
      return (await res.json<{ error: { code: string; fields: Record<string, string> } }>()).error;
    };
    expect((await shape(scores(a, 11, 4))).fields).toEqual({ 'scores.0.score': 'peer.validation.scoreRange' });
    expect((await shape(scores(a, 8, 4).slice(0, 2))).fields).toEqual({ scores: 'peer.validation.criteriaIncomplete' });
    const withDeliveryComment = scores(a, 8, 4);
    withDeliveryComment[1] = { ...withDeliveryComment[1], comment: 'x' };
    expect((await shape(withDeliveryComment)).fields).toEqual({ 'scores.1.comment': 'peer.validation.commentDisabled' });
    const missingScore = scores(a, 8, 4);
    missingScore[0] = { criterion_id: missingScore[0]?.criterion_id };
    expect((await shape(missingScore)).fields).toEqual({ 'scores.0.score': 'peer.validation.scoreRequired' });
    const scoredComment = scores(a, 8, 4);
    scoredComment[2] = { criterion_id: scoredComment[2]?.criterion_id, score: 3 };
    expect((await shape(scoredComment)).fields).toEqual({ 'scores.2.score': 'peer.validation.ratingDisabled' });
    // zod layer
    const z1 = await review(s(2), a, { target_group_id: g1.id, target_user_id: s(0).id, scores: scores(a, 8, 4) });
    expect((await z1.json<{ error: { fields: Record<string, string> } }>()).error.fields).toMatchObject({
      target_group_id: 'peer.validation.oneTarget',
    });
    const z2 = await review(s(2), a, { target_group_id: g1.id, scores: [...scores(a, 8, 4), ...scores(a, 8, 4)] });
    expect((await z2.json<{ error: { fields: Record<string, string> } }>()).error.fields).toMatchObject({
      scores: 'peer.validation.duplicateCriterion',
    });
    const noKey = await call('POST', `/activities/${a.id}/peer-reviews`, {
      body: { target_group_id: g1.id, scores: scores(a, 8, 4) },
      headers: await bearer(s(2)),
    });
    expect(await errCode(noKey)).toBe('common.errIdempotencyRequired');

    const key = crypto.randomUUID();
    const ok = await review(s(2), a, { target_group_id: g1.id, scores: scores(a, 8, 4, '很好') }, key);
    expect(ok.status, await ok.clone().text()).toBe(200);
    expect(await ok.json()).toEqual({
      activity_id: a.id,
      target_group_id: g1.id,
      target_user_id: null,
      rev: 1,
      accepted_at: expect.any(Number),
      ends_at: null,
      revise_allowed: false,
    });
    const replay = await review(s(2), a, { target_group_id: g1.id, scores: scores(a, 8, 4, '很好') }, key);
    expect(replay.status).toBe(200);
    expect(replay.headers.get('Idempotent-Replayed')).toBe('true');
    expect(await errCode(await review(s(2), a, { target_group_id: g1.id, scores: scores(a, 1, 1) }, key))).toBe(
      'common.errIdempotencyMismatch',
    );
    expect(await errCode(await review(s(2), a, { target_group_id: g1.id, scores: scores(a, 1, 1) }))).toBe('live.errAlreadyAnswered');
    expect((await review(s(3), a, { target_group_id: g1.id, scores: scores(a, 6, 5) })).status).toBe(200);
    // Ungrouped students may rate (raters are individuals).
    expect((await review(s(5), a, { target_group_id: g1.id, scores: scores(a, 7, 3) })).status).toBe(200);

    // Unknown group, staff only.
    const unknown = await targets(lc, a, [crypto.randomUUID()]);
    expect(unknown.status).toBe(400);
    expect((await unknown.json<{ error: { fields: Record<string, string> } }>()).error.fields).toEqual({
      'group_ids.0': 'peer.validation.unknownGroup',
    });
    const asStudent = await call('PUT', `/activities/${a.id}/peer/targets`, { body: { group_ids: [] }, headers: await bearer(s(0)) });
    expect(asStudent.status).toBe(403);

    // Switch: G1 is no longer reviewable, G2 is.
    expect(await (await targets(lc, a, [g2.id])).json()).toMatchObject({ group_ids: [g2.id] });
    expect(await errCode(await review(s(4), a, { target_group_id: g1.id, scores: scores(a, 9, 5) }))).toBe('peer.errNotTarget');
    expect((await review(s(4), a, { target_group_id: g2.id, scores: scores(a, 9, 5, '加油') })).status).toBe(200);

    // A peer activity takes no answers.
    const ans = await call('POST', `/activities/${a.id}/responses`, {
      body: { item_id: crypto.randomUUID(), answer: { text: 'x' } },
      headers: { ...(await bearer(s(0))), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(await errCode(ans)).toBe('live.errKindMismatch');

    // Results while live (DO).
    const live = await results(lc, a);
    expect(live).toMatchObject({ source: 'live', phase: 'open', mode: 'inter', reviewer_count: 4, current_targets: [{ group_id: g2.id }] });
    const byGroup = Object.fromEntries(live.targets.map((t) => [t.group_id, t]));
    // G1: content (8+6+7)/3 = 7, delivery (4+5+3)/3 = 4 → total 11; G2: 9 + 5 = 14.
    expect(byGroup[g1.id]).toMatchObject({ target_type: 'group', rank: 2, reviewer_count: 3, total_avg: 11 });
    expect(byGroup[g1.id]?.criteria[0]).toMatchObject({ avg: 7, count: 3 });
    expect(byGroup[g1.id]?.criteria[0]?.distribution).toEqual([0, 0, 0, 0, 0, 1, 1, 1, 0, 0]);
    expect(byGroup[g1.id]?.criteria[2]).toMatchObject({ avg: null, count: 0, distribution: [] });
    expect(byGroup[g2.id]).toMatchObject({ rank: 1, total_avg: 14 });
    expect(byGroup[g3.id]).toMatchObject({ rank: null, total_avg: null, reviewer_count: 0 });
    expect(live.targets.map((t) => t.group_id)).toEqual([g2.id, g1.id, g3.id]);
    expect(byGroup[g1.id]?.comments).toEqual(
      expect.arrayContaining([expect.objectContaining({ comment: '很好', reviewer_id: s(2).id, reviewer_name: expect.any(String) })]),
    );
    const hidden = await results(lc, a, '?hide_reviewers=true');
    expect(hidden.targets.flatMap((t) => t.comments).every((c) => c.reviewer_id === undefined)).toBe(true);
    // Students never read results (S-PEER-02).
    expect((await call('GET', `/activities/${a.id}/peer/results`, { headers: await bearer(s(0)) })).status).toBe(403);

    // Stop and settle: reviews and target history land in D1.
    expect((await call('POST', `/activities/${a.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    expect(await errCode(await targets(lc, a, [g1.id]))).toMatch(/live\.err(Settling|Closed)/);
    await drainAlarms(lc.stub);
    const act = await d1
      .prepare(`SELECT status, response_count, submission_count FROM activities WHERE id = ?`)
      .bind(a.id)
      .first<{ status: string; response_count: number; submission_count: number }>();
    expect(act).toEqual({ status: 'closed', response_count: 12, submission_count: 4 });
    // Staff see both counts; "n 人作答" in the question bank is the reviewers, not the score rows.
    const one = await call('GET', `/activities/${a.id}`, { headers: lc.staffHeaders });
    expect(await one.json()).toMatchObject({ response_count: 12, submission_count: 4 });
    const list = await call('GET', `/courses/${lc.cid}/activities`, { headers: lc.staffHeaders });
    expect((await list.json<{ results: { id: string }[] }>()).results.find((i) => i.id === a.id)).toMatchObject({
      response_count: 12,
      submission_count: 4,
    });
    const hist = await d1
      .prepare(`SELECT group_id, opened_at, closed_at FROM peer_targets WHERE activity_id = ? ORDER BY opened_at, group_id`)
      .bind(a.id)
      .all<{ group_id: string; opened_at: number; closed_at: number | null }>();
    expect(hist.results.map((h) => h.group_id)).toEqual([g1.id, g2.id]);
    expect(hist.results.every((h) => h.closed_at !== null)).toBe(true);
    const closed = await results(lc, a);
    expect(closed).toMatchObject({ source: 'd1', phase: 'closed', reviewer_count: 4, current_targets: [] });
    expect(closed.targets.map((t) => [t.group_id, t.rank, t.total_avg])).toEqual(
      live.targets.map((t) => [t.group_id, t.rank, t.total_avg]),
    );
    expect(await errCode(await targets(lc, a, [g1.id]))).toBe('live.errClosed');
  });

  it('anonymous activities never expose reviewers; allow_revise overwrites a review', async () => {
    const { lc, s, g1 } = await setup();
    const a = await createPeer(lc, 'inter', { anonymous: true });
    await open(lc, a, { allow_revise: true });
    await targets(lc, a, [g1.id]);
    expect((await review(s(2), a, { target_group_id: g1.id, scores: scores(a, 3, 3, '一') })).status).toBe(200);
    const again = await review(s(2), a, { target_group_id: g1.id, scores: scores(a, 9, 5, '二') });
    expect(await again.json()).toMatchObject({ rev: 2, revise_allowed: true });
    const r = await results(lc, a);
    const g = r.targets.find((t) => t.group_id === g1.id);
    expect(g).toMatchObject({ reviewer_count: 1, total_avg: 14 });
    // The revised review replaced the first one (content + suggestion comments), with no reviewer identity.
    expect(g?.comments).toEqual([
      { criterion_id: a.peer.criteria[0]?.id, comment: '二', submitted_at: expect.any(Number) },
      { criterion_id: a.peer.criteria[2]?.id, comment: '二', submitted_at: expect.any(Number) },
    ]);
  });
});

describe('staff progress push (no polling)', () => {
  it('a burst of reviews gives staff one throttled peer.progress with counts only; students get none', async () => {
    const { lc, s, g1 } = await setup();
    const a = await createPeer(lc, 'inter');
    await open(lc, a);
    await targets(lc, a, [g1.id]);
    const staff = (await connect(lc, lc.teacher)).socket;
    staff?.send('hello', {});
    await staff?.next('snapshot');
    const student = (await connect(lc, s(0))).socket;
    student?.send('hello', {});
    await student?.next('snapshot');
    for (const r of [s(2), s(3)]) expect((await review(r, a, { target_group_id: g1.id, scores: scores(a, 8, 4) })).status).toBe(200);
    await drainAlarms(lc.stub, { max: 1 });
    const p = await staff?.next('peer.progress');
    expect(p?.data).toEqual({ activity_id: a.id, run_no: 1, reviewer_count: 2, review_count: 2 });
    expect(staff?.messages.filter((m) => m.type === 'peer.progress')).toHaveLength(1);
    expect(student?.messages.some((m) => m.type === 'peer.progress')).toBe(false);
  });
});

describe('intra-group review (S-PEER-02)', () => {
  it('every group open by default; teammates only, not oneself; per-member results', async () => {
    const { lc, s, g1, g2 } = await setup();
    const a = await createPeer(lc, 'intra');
    const opened = await open(lc, a);
    expect(opened.status).toBe(200);
    expect((await results(lc, a)).current_targets.map((t) => t.group_id).sort()).toEqual(expect.arrayContaining([g1.id, g2.id]));

    expect((await review(s(0), a, { target_user_id: s(1).id, scores: scores(a, 9, 5, '可靠') })).status).toBe(200);
    expect((await review(s(1), a, { target_user_id: s(0).id, scores: scores(a, 7, 4) })).status).toBe(200);
    expect(await errCode(await review(s(0), a, { target_user_id: s(0).id, scores: scores(a, 9, 5) }))).toBe('peer.errSelfReview');
    expect(await errCode(await review(s(0), a, { target_user_id: s(2).id, scores: scores(a, 9, 5) }))).toBe('peer.errNotTarget');
    expect(await errCode(await review(s(0), a, { target_group_id: g1.id, scores: scores(a, 9, 5) }))).toBe('peer.errNotTarget');
    expect(await errCode(await review(s(5), a, { target_user_id: s(0).id, scores: scores(a, 9, 5) }))).toBe('live.errNoGroup');

    // Closing G2's window stops its members from rating each other.
    await targets(lc, a, [g1.id]);
    expect(await errCode(await review(s(2), a, { target_user_id: s(3).id, scores: scores(a, 9, 5) }))).toBe('peer.errNotTarget');

    const r = await results(lc, a);
    expect(r.mode).toBe('intra');
    expect(r.targets.filter((t) => t.target_type === 'user')).toHaveLength(5);
    const m1 = r.targets.find((t) => t.user_id === s(1).id);
    expect(m1).toMatchObject({ group_id: g1.id, rank: 1, total_avg: 14, reviewer_count: 1, display_name: expect.any(String) });
    expect(r.targets.find((t) => t.user_id === s(0).id)).toMatchObject({ rank: 2, total_avg: 11 });

    await call('POST', `/activities/${a.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    const rows = await d1
      .prepare(
        `SELECT reviewer_id, target_user_id, target_group_id FROM peer_reviews WHERE activity_id = ? AND run_no = 1 ORDER BY reviewer_id`,
      )
      .bind(a.id)
      .all<{ reviewer_id: string; target_user_id: string | null; target_group_id: string | null }>();
    expect(rows.results).toHaveLength(6);
    expect(rows.results.every((x) => x.target_group_id === null && x.target_user_id !== null)).toBe(true);
    expect((await results(lc, a)).targets.find((t) => t.user_id === s(1).id)).toMatchObject({ total_avg: 14 });
  });
});
