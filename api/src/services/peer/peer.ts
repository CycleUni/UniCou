/**
 * Peer review (M5-B07; T-PEER-01～04, S-PEER-01～02, D-01; SDD §8.3, §9.2, §10.3, §10.6).
 *  - Definition: criteria rows (peer_criteria) + mode in activities.settings_json ($.peer_mode).
 *  - Play: the D-14 group snapshot of the run decides the groups; the DO owns targets and reviews while live.
 *  - Results: DO while live, D1 after settle; staff only (no student history of group peer review is kept).
 */
import { and, asc, eq, exists, isNull, sql } from 'drizzle-orm';
import { alias } from 'drizzle-orm/pg-core';
import {
  activities,
  activityGroupSnapshots,
  createDb,
  groups,
  peerCriteria,
  peerReviews,
  users,
  type Database,
  type Statement,
} from '../../db';
import { renderDisplayName, renderSnapshotGroupName } from '../../lib/defaultNames';
import { uiLocale, type UiLocale } from '../../lib/localeText';
import type { Env } from '../../env';
import type { PeerTargetsState, SubmitPeerReviewResult, LivePeerReview } from '../../durable-objects/live/CourseLive';
import type { Actor } from '../../durable-objects/live/protocol';
import type { LiveGroup } from '../../durable-objects/live/units/activity';
import { loadPeerConfig, type PeerConfig, type PeerMode } from '../../durable-objects/live/units/peer';
import { sha256Hex } from '../../lib/crypto';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { inList, jsonCol, jsonRows } from '../../lib/sql';
import type { PeerReviewBody, PeerSettingsInput } from '../../schemas/peer';
import { liveStub, unwrap } from '../live/liveClient';
import { auditorIds } from '../roster/counted';
import { computePeerResults, type PeerResults } from './results';
import { notifyCourseStudents } from '../notify/inbox';

export type { PeerConfig };

// ── definition (T-PEER-01/02) ───────────────────────────
export const peerSettingsJson = (mode: PeerMode) => JSON.stringify({ peer_mode: mode });

type Guard = { updatedAt: number; rev: number };

/** `EXISTS` guard: the activity row still carries the values the guarded UPDATE of this batch wrote. */
function guardApplied(db: Database, activityId: string, guard: Guard) {
  return exists(
    db
      .select({ x: sql`1` })
      .from(activities)
      .where(and(eq(activities.id, activityId), eq(activities.updatedAt, guard.updatedAt), eq(activities.rev, guard.rev))),
  );
}

/**
 * Insert the criteria of a peer activity (one json_each statement, joins the caller's db.batch).
 * insert().select(sql) lists every column in table order (id, activity_id, sort, name, max_score,
 * descriptions_json, rating_enabled, comment_enabled).
 */
export function peerCriteriaInsert(db: Database, activityId: string, settings: PeerSettingsInput, guard?: Guard) {
  const rows = JSON.stringify(
    settings.criteria.map((c, i) => ({
      id: uuidv7(),
      sort: i,
      name: c.name,
      max: c.max_score,
      d: c.descriptions && c.descriptions.length > 0 ? JSON.stringify(c.descriptions) : null,
      r: c.rating_enabled ? 1 : 0,
      m: c.comment_enabled ? 1 : 0,
    })),
  );
  return db.insert(peerCriteria).select(
    sql`SELECT ${jsonCol('j', 'id')}, ${activityId}, ${jsonCol('j', 'sort')}, ${jsonCol('j', 'name')}, ${jsonCol('j', 'max')},
                 ${jsonCol('j', 'd')}, ${jsonCol('j', 'r')}, ${jsonCol('j', 'm')} FROM ${jsonRows(rows, 'j', ['d', 'id', 'm', 'max', 'name', 'r', 'sort'])}${
                   guard === undefined ? sql`` : sql` WHERE ${guardApplied(db, activityId, guard)}`
                 }`,
  );
}

/** Replace mode + criteria of a never-played peer activity, inside the guarded update batch. */
export function replacePeer(db: Database, activityId: string, settings: PeerSettingsInput, guard: Guard) {
  return [
    db.delete(peerCriteria).where(and(eq(peerCriteria.activityId, activityId), guardApplied(db, activityId, guard))),
    peerCriteriaInsert(db, activityId, settings, guard),
    db
      .update(activities)
      .set({
        settingsJson: sql`(jsonb_set(COALESCE(${activities.settingsJson}, '{}')::jsonb, '{peer_mode}', to_jsonb(${settings.mode}::text)))::text`,
      })
      .where(and(eq(activities.id, activityId), eq(activities.updatedAt, guard.updatedAt), eq(activities.rev, guard.rev))),
  ] as const;
}

export async function loadPeerDefinition(env: Env, activityId: string): Promise<PeerConfig> {
  return loadPeerConfig(env.UNICOU_DB, activityId);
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

/**
 * Copy criteria for course-to-course activity copies (T-CRS-07); `map` is old → new activity id. Returns the
 * insert (zero or one) for the caller's all-or-nothing db.batch.
 */
export async function copyPeerCriteria(db: Database, map: readonly { o: string; n: string }[]): Promise<Statement[]> {
  if (map.length === 0) return [];
  const results = await db
    .select({ id: peerCriteria.id, activity_id: peerCriteria.activityId })
    .from(peerCriteria)
    .where(
      inList(
        peerCriteria.activityId,
        map.map((m) => m.o),
      ),
    )
    .orderBy(asc(peerCriteria.activityId), asc(peerCriteria.sort), asc(peerCriteria.id));
  if (results.length === 0) return [];
  const newAct = new Map(map.map((m) => [m.o, m.n]));
  const pairs = JSON.stringify(results.map((r) => ({ o: r.id, n: uuidv7(), a: newAct.get(r.activity_id) ?? '' })));
  return [
    db.insert(peerCriteria).select(
      sql`SELECT ${jsonCol('m', 'n')}, ${jsonCol('m', 'a')}, c.sort, c.name, c.max_score, c.descriptions_json, c.rating_enabled, c.comment_enabled
              FROM ${jsonRows(pairs, 'm', ['a', 'n', 'o'])} JOIN ${peerCriteria} c ON c.id = ${jsonCol('m', 'o')}`,
    ),
  ];
}

/** Student view of their snapshotted group with teammates' names (S-PEER-02 needs whom to rate). */
export async function myPeerGroup(
  env: Env,
  activityId: string,
  runNo: number,
  userId: string,
  locale: UiLocale = 'zh-TW',
): Promise<{ group_id: string; group_name: string; members: { user_id: string; display_name: string }[] } | null> {
  const db = createDb(env.UNICOU_DB);
  const s = activityGroupSnapshots;
  const mine = alias(activityGroupSnapshots, 'mine');
  const results = await db
    .select({
      group_id: s.groupId,
      group_name: s.groupName,
      user_id: s.userId,
      display_name: users.displayName,
      display_name_kind: users.displayNameKind,
      default_number: groups.defaultNumber,
      current_name: groups.name,
    })
    .from(s)
    .innerJoin(users, eq(users.id, s.userId))
    .leftJoin(groups, eq(groups.id, s.groupId))
    .where(
      and(
        eq(s.activityId, activityId),
        eq(s.runNo, runNo),
        eq(
          s.groupId,
          db
            .select({ g: mine.groupId })
            .from(mine)
            .where(and(eq(mine.activityId, activityId), eq(mine.runNo, runNo), eq(mine.userId, userId))),
        ),
      ),
    )
    .orderBy(asc(users.displayName), asc(s.userId));
  const first = results[0];
  if (first === undefined) return null;
  return {
    group_id: first.group_id,
    group_name: renderSnapshotGroupName(first.group_name, first.default_number, first.current_name, locale),
    members: results.map((r) => ({
      user_id: r.user_id,
      display_name: renderDisplayName(r.display_name, r.display_name_kind, locale),
    })),
  };
}

// ── live (T-PEER-03, S-PEER-01/02) ──────────────────────
interface PeerRow {
  id: string;
  course_id: string;
  title: string;
  kind: string;
  status: string;
  run_no: number;
  anonymous: boolean;
  settings_json: string | null;
}

async function peerRow(env: Env, id: string): Promise<PeerRow> {
  const [r] = await createDb(env.UNICOU_DB)
    .select({
      id: activities.id,
      course_id: activities.courseId,
      title: activities.title,
      kind: activities.kind,
      status: activities.status,
      run_no: activities.runNo,
      anonymous: activities.anonymous,
      settings_json: activities.settingsJson,
    })
    .from(activities)
    .where(and(eq(activities.id, id), isNull(activities.deletedAt)))
    .limit(1);
  if (!r) throw new AppError('common.errNotFound');
  if (r.kind !== 'peer') throw new AppError('peer.errNotPeer');
  return r;
}

const LIVE = ['open', 'closing', 'flushing', 'flush_failed'];

export async function setPeerTargets(env: Env, id: string, groupIds: string[]): Promise<PeerTargetsState> {
  const r = await peerRow(env, id);
  if (r.status === 'closing' || r.status === 'flushing' || r.status === 'flush_failed') throw new AppError('live.errSettling');
  if (r.status !== 'open') throw new AppError('live.errClosed');
  const state = unwrap(await liveStub(env, r.course_id).setPeerTargets({ courseId: r.course_id, activityId: id, groupIds }));
  // Notification center: peer targets are assigned. Who reviews whom lives in the DO, so every active student
  // is told; the dedupe key carries the target set, so re-assigning the same set does not re-notify.
  if (groupIds.length > 0)
    await notifyCourseStudents(env, r.course_id, {
      kind: 'peer_assigned',
      refId: id,
      text: { template: 'peer_assigned', name: r.title },
      dedupeKey: `peer_assigned:${id}:${r.run_no}:${[...groupIds].sort().join(',')}`,
    });
  return state;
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
async function snapshotGroupsOf(env: Env, activityId: string, runNo: number, locale: UiLocale): Promise<LiveGroup[]> {
  const s = activityGroupSnapshots;
  const results = await createDb(env.UNICOU_DB)
    .select({
      group_id: s.groupId,
      group_name: s.groupName,
      user_id: s.userId,
      default_number: groups.defaultNumber,
      current_name: groups.name,
    })
    .from(s)
    .leftJoin(groups, eq(groups.id, s.groupId))
    .where(and(eq(s.activityId, activityId), eq(s.runNo, runNo)))
    .orderBy(asc(s.groupId), asc(s.userId));
  const byId = new Map<string, LiveGroup>();
  for (const m of results) {
    const g = byId.get(m.group_id) ?? {
      id: m.group_id,
      name: renderSnapshotGroupName(m.group_name, m.default_number, m.current_name, locale),
      user_ids: [],
    };
    g.user_ids.push(m.user_id);
    byId.set(m.group_id, g);
  }
  return [...byId.values()];
}

export async function peerResults(env: Env, id: string, opts: { hideReviewers: boolean; viewerId?: string }): Promise<PeerResults> {
  const [viewer] =
    opts.viewerId === undefined
      ? []
      : await createDb(env.UNICOU_DB).select({ locale: users.locale }).from(users).where(eq(users.id, opts.viewerId)).limit(1);
  const locale = uiLocale(viewer?.locale);
  const r = await peerRow(env, id);
  const def = await loadPeerDefinition(env, id);
  let source: 'live' | 'd1' | 'none' = 'none';
  let phase = r.status;
  let reviews: LivePeerReview[] = [];
  let groupList: LiveGroup[] = [];
  let targets: { group_id: string; group_name: string; opened_at: number }[] = [];
  if (LIVE.includes(r.status)) {
    const live = unwrap(await liveStub(env, r.course_id).readPeer({ courseId: r.course_id, activityId: id }));
    if (!live.gone) {
      source = 'live';
      phase = live.phase;
      reviews = live.reviews;
      groupList = live.groups;
      targets = live.targets;
    } else console.error(JSON.stringify({ level: 'error', msg: 'live.statusLag', activity_id: id, d1_status: r.status }));
  }
  if (source === 'none' && r.status !== 'draft' && r.status !== 'ready') {
    const pr = peerReviews;
    reviews = await createDb(env.UNICOU_DB)
      .select({
        id: pr.id,
        activity_id: pr.activityId,
        run_no: pr.runNo,
        reviewer_id: pr.reviewerId,
        target_group_id: pr.targetGroupId,
        target_user_id: pr.targetUserId,
        criterion_id: pr.criterionId,
        score: pr.score,
        comment: pr.comment,
        submitted_at: pr.submittedAt,
        rev: pr.rev,
      })
      .from(pr)
      .where(and(eq(pr.activityId, id), eq(pr.runNo, r.run_no)))
      .orderBy(asc(pr.submittedAt), asc(pr.id));
    groupList = await snapshotGroupsOf(env, id, r.run_no, locale);
    source = 'd1';
  }
  // An auditing student's ratings are not part of the results (SDD §22.43), live or settled.
  const auditors = await auditorIds(env, r.course_id);
  reviews = reviews.filter((x) => !auditors.has(x.reviewer_id));
  const anonymous = r.anonymous;
  const showReviewers = !anonymous && !opts.hideReviewers;
  const ids = new Set<string>(def.mode === 'intra' ? groupList.flatMap((g) => g.user_ids) : []);
  if (showReviewers) for (const x of reviews) ids.add(x.reviewer_id);
  const names = new Map<string, string>();
  if (ids.size > 0) {
    const results = await createDb(env.UNICOU_DB)
      .select({ id: users.id, display_name: users.displayName, display_name_kind: users.displayNameKind })
      .from(users)
      .where(inList(users.id, [...ids]));
    for (const u of results) names.set(u.id, renderDisplayName(u.display_name, u.display_name_kind, locale));
  }
  return computePeerResults({
    activityId: id,
    runNo: r.run_no,
    source,
    phase,
    anonymous,
    showReviewers,
    config: def,
    groups: groupList,
    reviews,
    names,
    targets,
  });
}
