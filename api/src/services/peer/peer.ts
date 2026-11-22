/**
 * Peer review (M5-B07; T-PEER-01～04, S-PEER-01～02, D-01; SDD §8.3, §9.2, §10.3, §10.6).
 *  - Definition: criteria rows (peer_criteria) + mode in activities.settings_json ($.peer_mode).
 *  - Play: the D-14 group snapshot of the run decides the groups; the DO owns targets and reviews while live.
 *  - Results: DO while live, D1 after settle; staff only (分組互評的學生歷史紀錄不留底，僅教師可見).
 */
import type { Env } from '../../env';
import type { PeerTargetsState, SubmitPeerReviewResult, LivePeerReview } from '../../durable-objects/live/CourseLive';
import type { Actor } from '../../durable-objects/live/protocol';
import type { LiveGroup } from '../../durable-objects/live/units/activity';
import { loadPeerConfig, type PeerConfig, type PeerMode } from '../../durable-objects/live/units/peer';
import { sha256Hex } from '../../lib/crypto';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import type { PeerReviewBody, PeerSettingsInput } from '../../schemas/peer';
import { liveStub, unwrap } from '../live/liveClient';
import { computePeerResults, type PeerResults } from './results';

export type { PeerConfig };

// ── definition (T-PEER-01/02) ───────────────────────────
export const peerSettingsJson = (mode: PeerMode) => JSON.stringify({ peer_mode: mode });

/** Insert the criteria of a peer activity (one statement, json_each). */
export function peerCriteriaStmt(env: Env, activityId: string, settings: PeerSettingsInput, guard?: { updatedAt: number; rev: number }) {
  const rows = settings.criteria.map((c, i) => ({
    id: uuidv7(),
    sort: i,
    name: c.name,
    max: c.max_score,
    d: c.descriptions && c.descriptions.length > 0 ? JSON.stringify(c.descriptions) : null,
    r: c.rating_enabled ? 1 : 0,
    m: c.comment_enabled ? 1 : 0,
  }));
  return env.DB.prepare(
    `INSERT INTO peer_criteria (id, activity_id, sort, name, max_score, descriptions_json, rating_enabled, comment_enabled)
     SELECT json_extract(value, '$.id'), ?1, json_extract(value, '$.sort'), json_extract(value, '$.name'), json_extract(value, '$.max'),
            json_extract(value, '$.d'), json_extract(value, '$.r'), json_extract(value, '$.m') FROM json_each(?2)
      WHERE ?3 IS NULL OR EXISTS (SELECT 1 FROM activities WHERE id = ?1 AND updated_at = ?3 AND rev = ?4)`,
  ).bind(activityId, JSON.stringify(rows), guard?.updatedAt ?? null, guard?.rev ?? null);
}

/** Replace mode + criteria of a never-played peer activity, inside the guarded update batch. */
export function replacePeerStmts(env: Env, activityId: string, settings: PeerSettingsInput, guard: { updatedAt: number; rev: number }) {
  return [
    env.DB.prepare(
      `DELETE FROM peer_criteria WHERE activity_id = ? AND EXISTS (SELECT 1 FROM activities WHERE id = ? AND updated_at = ? AND rev = ?)`,
    ).bind(activityId, activityId, guard.updatedAt, guard.rev),
    peerCriteriaStmt(env, activityId, settings, guard),
    env.DB.prepare(
      `UPDATE activities SET settings_json = json_set(COALESCE(settings_json, '{}'), '$.peer_mode', ?) WHERE id = ? AND updated_at = ? AND rev = ?`,
    ).bind(settings.mode, activityId, guard.updatedAt, guard.rev),
  ];
}

export async function loadPeerDefinition(env: Env, activityId: string): Promise<PeerConfig> {
  return loadPeerConfig(env.DB, activityId);
}

/** Definition back in input form (duplicate). */
export function peerAsInput(p: PeerConfig): PeerSettingsInput {
  return {
    mode: p.mode,
    criteria: p.criteria.map((c) => ({
      name: c.name,
      max_score: c.max_score,
      descriptions: c.descriptions,
      rating_enabled: c.rating_enabled,
      comment_enabled: c.comment_enabled,
    })),
  };
}

/** Copy criteria for course-to-course activity copies (T-CRS-07); `map` is old → new activity id. */
export async function copyPeerCriteriaStmts(env: Env, map: readonly { o: string; n: string }[]): Promise<D1PreparedStatement[]> {
  if (map.length === 0) return [];
  const { results } = await env.DB.prepare(
    `SELECT id, activity_id FROM peer_criteria WHERE activity_id IN (SELECT value FROM json_each(?)) ORDER BY activity_id, sort, id`,
  )
    .bind(JSON.stringify(map.map((m) => m.o)))
    .all<{ id: string; activity_id: string }>();
  if (results.length === 0) return [];
  const newAct = new Map(map.map((m) => [m.o, m.n]));
  const pairs = results.map((r) => ({ o: r.id, n: uuidv7(), a: newAct.get(r.activity_id) ?? '' }));
  return [
    env.DB.prepare(
      `INSERT INTO peer_criteria (id, activity_id, sort, name, max_score, descriptions_json, rating_enabled, comment_enabled)
       SELECT json_extract(m.value, '$.n'), json_extract(m.value, '$.a'), c.sort, c.name, c.max_score, c.descriptions_json, c.rating_enabled, c.comment_enabled
         FROM json_each(?1) m JOIN peer_criteria c ON c.id = json_extract(m.value, '$.o')`,
    ).bind(JSON.stringify(pairs)),
  ];
}

/** Student view of their snapshotted group with teammates' names (S-PEER-02 needs whom to rate). */
export async function myPeerGroup(
  env: Env,
  activityId: string,
  runNo: number,
  userId: string,
): Promise<{ group_id: string; group_name: string; members: { user_id: string; display_name: string }[] } | null> {
  const { results } = await env.DB.prepare(
    `SELECT s.group_id, s.group_name, s.user_id, u.display_name FROM activity_group_snapshots s JOIN users u ON u.id = s.user_id
      WHERE s.activity_id = ?1 AND s.run_no = ?2
        AND s.group_id = (SELECT group_id FROM activity_group_snapshots WHERE activity_id = ?1 AND run_no = ?2 AND user_id = ?3)
      ORDER BY u.display_name, s.user_id`,
  )
    .bind(activityId, runNo, userId)
    .all<{ group_id: string; group_name: string; user_id: string; display_name: string }>();
  const first = results[0];
  if (first === undefined) return null;
  return {
    group_id: first.group_id,
    group_name: first.group_name,
    members: results.map((r) => ({ user_id: r.user_id, display_name: r.display_name })),
  };
}

// ── live (T-PEER-03, S-PEER-01/02) ──────────────────────
interface PeerRow {
  id: string;
  course_id: string;
  kind: string;
  status: string;
  run_no: number;
  anonymous: number;
  settings_json: string | null;
}

async function peerRow(env: Env, id: string): Promise<PeerRow> {
  const r = await env.DB.prepare(
    `SELECT id, course_id, kind, status, run_no, anonymous, settings_json FROM activities WHERE id = ? AND deleted_at IS NULL`,
  )
    .bind(id)
    .first<PeerRow>();
  if (r === null) throw new AppError('common.errNotFound');
  if (r.kind !== 'peer') throw new AppError('peer.errNotPeer');
  return r;
}

const LIVE = ['open', 'closing', 'flushing', 'flush_failed'];

export async function setPeerTargets(env: Env, id: string, groupIds: string[]): Promise<PeerTargetsState> {
  const r = await peerRow(env, id);
  if (r.status === 'closing' || r.status === 'flushing' || r.status === 'flush_failed') throw new AppError('live.errSettling');
  if (r.status !== 'open') throw new AppError('live.errClosed');
  return unwrap(await liveStub(env, r.course_id).setPeerTargets({ courseId: r.course_id, activityId: id, groupIds }));
}

export async function submitPeerReview(
  env: Env,
  id: string,
  actor: Actor,
  body: PeerReviewBody,
  idemKey: string,
): Promise<SubmitPeerReviewResult> {
  const r = await peerRow(env, id);
  const bodyHash = await sha256Hex(JSON.stringify(body));
  return unwrap(
    await liveStub(env, r.course_id).submitPeerReview({
      courseId: r.course_id,
      activityId: id,
      actor,
      targetGroupId: body.target_group_id,
      targetUserId: body.target_user_id,
      scores: body.scores,
      idemKey,
      bodyHash,
    }),
  );
}

// ── results (T-PEER-04) ─────────────────────────────────
async function snapshotGroupsOf(env: Env, activityId: string, runNo: number): Promise<LiveGroup[]> {
  const { results } = await env.DB.prepare(
    `SELECT group_id, group_name, user_id FROM activity_group_snapshots WHERE activity_id = ? AND run_no = ? ORDER BY group_id, user_id`,
  )
    .bind(activityId, runNo)
    .all<{ group_id: string; group_name: string; user_id: string }>();
  const groups = new Map<string, LiveGroup>();
  for (const m of results) {
    const g = groups.get(m.group_id) ?? { id: m.group_id, name: m.group_name, user_ids: [] };
    g.user_ids.push(m.user_id);
    groups.set(m.group_id, g);
  }
  return [...groups.values()];
}

export async function peerResults(env: Env, id: string, opts: { hideReviewers: boolean }): Promise<PeerResults> {
  const r = await peerRow(env, id);
  const def = await loadPeerDefinition(env, id);
  let source: 'live' | 'd1' | 'none' = 'none';
  let phase = r.status;
  let reviews: LivePeerReview[] = [];
  let groups: LiveGroup[] = [];
  let targets: { group_id: string; group_name: string; opened_at: number }[] = [];
  if (LIVE.includes(r.status)) {
    const live = unwrap(await liveStub(env, r.course_id).readPeer({ courseId: r.course_id, activityId: id }));
    if (!live.gone) {
      source = 'live';
      phase = live.phase;
      reviews = live.reviews;
      groups = live.groups;
      targets = live.targets;
    } else console.error(JSON.stringify({ level: 'error', msg: 'live.statusLag', activity_id: id, d1_status: r.status }));
  }
  if (source === 'none' && r.status !== 'draft' && r.status !== 'ready') {
    const { results } = await env.DB.prepare(
      `SELECT id, activity_id, run_no, reviewer_id, target_group_id, target_user_id, criterion_id, score, comment, submitted_at, rev
         FROM peer_reviews WHERE activity_id = ? AND run_no = ? ORDER BY submitted_at, id`,
    )
      .bind(id, r.run_no)
      .all<LivePeerReview>();
    reviews = results;
    groups = await snapshotGroupsOf(env, id, r.run_no);
    source = 'd1';
  }
  const anonymous = r.anonymous === 1;
  const showReviewers = !anonymous && !opts.hideReviewers;
  const ids = new Set<string>(def.mode === 'intra' ? groups.flatMap((g) => g.user_ids) : []);
  if (showReviewers) for (const x of reviews) ids.add(x.reviewer_id);
  const names = new Map<string, string>();
  if (ids.size > 0) {
    const { results } = await env.DB.prepare(`SELECT id, display_name FROM users WHERE id IN (SELECT value FROM json_each(?))`)
      .bind(JSON.stringify([...ids]))
      .all<{ id: string; display_name: string }>();
    for (const u of results) names.set(u.id, u.display_name);
  }
  return computePeerResults({
    activityId: id,
    runNo: r.run_no,
    source,
    phase,
    anonymous,
    showReviewers,
    config: def,
    groups,
    reviews,
    names,
    targets,
  });
}
