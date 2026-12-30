/**
 * Peer review unit (M5-B07; T-PEER-01～04, S-PEER-01～02; SDD §10.3). A `peer` activity is an ordinary
 * activity unit (same phases, outbox and D1 status row) whose accepted writes are reviews instead of
 * answers. Flush steps: peer_targets → peer_reviews → verify (counts + rev sum of the run's reviews).
 */
import { and, asc, eq, gt, inArray, sql, type SQL } from 'drizzle-orm';
import { activities, createDb, peerCriteria, peerReviews, peerTargets, type Database, runBatch } from '../../../db';
import { POLICY } from '../../../lib/policy';
import type { Phase } from '../policies/checkIn';
import type { Store, UnitRow } from '../store';
import type { FlushRow, Stmt, UnitAdapter } from './adapter';
import { activityAdapter, type ActivityConfig, type LiveGroup } from './activity';
import { PeerStore, type PeerReviewRow, type PeerTargetRow } from './peerStore';
import { jsonCol, jsonField, jsonRows } from '../../../lib/sql';

export type PeerMode = 'inter' | 'intra';

export interface PeerCriterion {
  id: string;
  name: string;
  max_score: number;
  descriptions: string[] | null;
  rating_enabled: boolean;
  comment_enabled: boolean;
}

export interface PeerConfig {
  mode: PeerMode;
  criteria: PeerCriterion[];
}

export const PEER_TARGETS_EVENT = 'peer.targets';

export const isPeerConfig = (c: Pick<ActivityConfig, 'kind'>) => c.kind === 'peer';
export const isPeerUnit = (u: Pick<UnitRow, 'kind' | 'config_json'>) =>
  u.kind === 'activity' && (JSON.parse(u.config_json) as ActivityConfig).kind === 'peer';

export const peerOf = (c: ActivityConfig): PeerConfig => c.peer ?? { mode: 'inter', criteria: [] };

export const groupOfUser = (c: ActivityConfig, userId: string): LiveGroup | null =>
  (c.groups ?? []).find((g) => g.user_ids.includes(userId)) ?? null;

// ── flush ─────────────────────────────────────────────────
// insert().select(sql) lists every column in table order. `WHERE true` keeps SQLite from reading ON CONFLICT as a join.
function targetsStmt(db: Database, unit: UnitRow, rows: readonly PeerTargetRow[]): Stmt {
  // Targets still open when the activity stopped close at its effective end.
  const end = unit.effective_end_at ?? unit.sealed_at ?? unit.opened_at;
  const json = JSON.stringify(rows.map((r) => ({ g: r.group_id, o: r.opened_at, c: r.closed_at })));
  return db
    .insert(peerTargets)
    .select(
      sql`SELECT ${unit.unit_id}, ${unit.run_no}, ${jsonCol('j', 'g')}, ${jsonCol('j', 'o')}, COALESCE(${jsonCol('j', 'c')}, ${end})
            FROM ${jsonRows(json, 'j', ['at', 'c:bigint', 'g', 'id', 'm', 'o', 'r', 'rev', 's', 'tg', 'tu'])} WHERE true`,
    )
    .onConflictDoUpdate({
      target: [peerTargets.activityId, peerTargets.groupId, peerTargets.openedAt],
      set: { closedAt: sql`excluded.closed_at` },
    });
}

function reviewsStmt(db: Database, unit: UnitRow, rows: readonly PeerReviewRow[]): Stmt {
  const json = JSON.stringify(
    rows.map((r) => ({
      id: r.id,
      r: r.reviewer_id,
      tg: r.target_group_id,
      tu: r.target_user_id,
      c: r.criterion_id,
      s: r.score,
      m: r.comment,
      at: r.submitted_at,
      rev: r.rev,
    })),
  );
  return db
    .insert(peerReviews)
    .select(
      sql`SELECT ${jsonCol('j', 'id')}, ${unit.unit_id}, ${unit.run_no}, ${jsonCol('j', 'r')}, ${jsonCol('j', 'tg')},
                 ${jsonCol('j', 'tu')}, ${jsonCol('j', 'c')}, ${jsonCol('j', 's')}, ${jsonCol('j', 'm')},
                 ${jsonCol('j', 'at')}, ${jsonCol('j', 'rev')}
            FROM ${jsonRows(json, 'j', ['at', 'c:text', 'g', 'id', 'm', 'o', 'r', 'rev', 's', 'tg', 'tu'])} WHERE true`,
    )
    .onConflictDoUpdate({
      target: peerReviews.id,
      set: {
        score: sql`excluded.score`,
        comment: sql`excluded.comment`,
        submittedAt: sql`excluded.submitted_at`,
        rev: sql`excluded.rev`,
      },
      setWhere: sql`excluded.rev > ${peerReviews.rev}`,
    });
}

/**
 * SDD §10.3.5 for peer reviews: `closed` only if D1 holds exactly the sealed review rows (count, rev sum,
 * distinct reviewers). response_count = review rows, submission_count = reviewers. Peer reviews are not
 * part of course statistics (stats exclude kind = 'peer'), so stats_rev is left alone.
 */
function verifyStmts(db: Database, unit: UnitRow, _courseId: string, now: number): Stmt[] {
  const c = JSON.parse(unit.config_json) as ActivityConfig;
  const run = and(eq(peerReviews.activityId, unit.unit_id), eq(peerReviews.runNo, unit.run_no));
  return [
    db
      .update(activities)
      .set({
        status: 'closed',
        closedAt: unit.effective_end_at,
        flushedAt: now,
        statusChangedAt: now,
        responseCount: unit.sealed_count,
        submissionCount: unit.sealed_sub_count,
        closeReason: sql`COALESCE(${activities.closeReason}, ${unit.close_reason})`,
        allowRevise: c.allow_revise,
        showNames: c.show_names,
        endsAt: unit.ends_at,
      })
      .where(
        and(
          eq(activities.id, unit.unit_id),
          eq(activities.runNo, unit.run_no),
          inArray(activities.status, ['closing', 'flushing', 'flush_failed']),
          sql`(SELECT COUNT(*) FROM ${peerReviews} WHERE ${run}) = ${unit.sealed_count}`,
          sql`(SELECT COALESCE(SUM(${peerReviews.rev}), 0) FROM ${peerReviews} WHERE ${run}) = ${unit.sealed_rev_sum}`,
          sql`(SELECT COUNT(DISTINCT ${peerReviews.reviewerId}) FROM ${peerReviews} WHERE ${run}) = ${unit.sealed_sub_count}`,
        ),
      ),
  ];
}

const peerStoreOf = (store: Store) => new PeerStore(store.sql);

export const peerAdapter: UnitAdapter = {
  ...activityAdapter,
  steps: ['peer_targets', 'peer_reviews'],
  rows: (store: Store, unit: UnitRow, step: string, cursor: number, limit: number): FlushRow[] =>
    step === 'peer_targets'
      ? peerStoreOf(store).targetsAfter(unit.unit_id, cursor, limit)
      : peerStoreOf(store).reviewsAfter(unit.unit_id, cursor, limit),
  chunkStmt: (db, unit, step, rows) =>
    step === 'peer_targets'
      ? targetsStmt(db, unit, rows as readonly PeerTargetRow[])
      : reviewsStmt(db, unit, rows as readonly PeerReviewRow[]),
  totals: (store, unit) => peerStoreOf(store).totals(unit.unit_id),
  verifyStmts,
  settledData: (unit) => ({ activity_id: unit.unit_id, run_no: unit.run_no, response_count: unit.sealed_count ?? 0, kind: 'peer' }),
};

// ── acceptance (pure) ─────────────────────────────────────
export interface ScoreInput {
  criterion_id: string;
  score?: number | null | undefined;
  comment?: string | null | undefined;
}

export type PeerVerdict =
  | {
      ok: true;
      targetKey: string;
      targetGroupId: string | null;
      targetUserId: string | null;
      rows: { criterion_id: string; score: number | null; comment: string | null }[];
    }
  | { ok: false; code: string; fields?: Record<string, string> };

/**
 * Review acceptance, mirroring SDD §10.4: open window (with the 1.5 s receive grace) → target rules →
 * one review per target unless allow_revise → per-criterion shape (D-01 range, rating / comment switches).
 *  - inter: the target group must be among the open targets and not the reviewer's own group;
 *  - intra: the reviewer's group must be open and the target a teammate other than the reviewer.
 */
export function acceptPeerReview(input: {
  phase: Phase;
  now: number;
  endsAt: number | null;
  effectiveEndAt: number | null;
  closeReason: string | null;
  config: ActivityConfig;
  reviewerId: string;
  targetGroupId?: string | undefined;
  targetUserId?: string | undefined;
  scores: readonly ScoreInput[];
  openTargets: ReadonlySet<string>;
  alreadyReviewed: (targetKey: string) => boolean;
}): PeerVerdict {
  const grace = POLICY.LIVE_SUBMIT_GRACE_MS;
  const { phase, now } = input;
  if (phase !== 'open' && phase !== 'closing') return { ok: false, code: 'live.errClosed' };
  if (input.endsAt !== null && now > input.endsAt + grace) return { ok: false, code: 'live.errTimeUp' };
  if (phase === 'closing' && (input.effectiveEndAt === null || now > input.effectiveEndAt + grace))
    return { ok: false, code: input.closeReason === 'timer' ? 'live.errTimeUp' : 'live.errClosed' };

  const peer = peerOf(input.config);
  const mine = groupOfUser(input.config, input.reviewerId);
  let targetKey: string;
  if (peer.mode === 'inter') {
    const g = input.targetGroupId;
    if (g === undefined || !input.openTargets.has(g)) return { ok: false, code: 'peer.errNotTarget' };
    if (mine?.id === g) return { ok: false, code: 'peer.errOwnGroup' };
    targetKey = `g:${g}`;
  } else {
    const u = input.targetUserId;
    if (mine === null) return { ok: false, code: 'live.errNoGroup' };
    if (u === input.reviewerId) return { ok: false, code: 'peer.errSelfReview' };
    if (u === undefined || !input.openTargets.has(mine.id) || !mine.user_ids.includes(u)) return { ok: false, code: 'peer.errNotTarget' };
    targetKey = `u:${u}`;
  }
  if (input.alreadyReviewed(targetKey) && !input.config.allow_revise) return { ok: false, code: 'live.errAlreadyAnswered' };

  const fields: Record<string, string> = {};
  const byId = new Map(peer.criteria.map((c) => [c.id, c]));
  const rows: { criterion_id: string; score: number | null; comment: string | null }[] = [];
  input.scores.forEach((s, i) => {
    const c = byId.get(s.criterion_id);
    if (c === undefined) {
      fields[`scores.${i}.criterion_id`] = 'peer.validation.unknownCriterion';
      return;
    }
    const score = s.score ?? null;
    const comment = (s.comment ?? '').trim() === '' ? null : (s.comment ?? '').trim();
    if (c.rating_enabled) {
      if (score === null) fields[`scores.${i}.score`] = 'peer.validation.scoreRequired';
      else if (score < 1 || score > c.max_score) fields[`scores.${i}.score`] = 'peer.validation.scoreRange';
    } else if (score !== null) fields[`scores.${i}.score`] = 'peer.validation.ratingDisabled';
    if (!c.comment_enabled && comment !== null) fields[`scores.${i}.comment`] = 'peer.validation.commentDisabled';
    if (comment !== null && Array.from(comment).length > 1000) fields[`scores.${i}.comment`] = 'peer.validation.commentTooLong';
    rows.push({ criterion_id: c.id, score: c.rating_enabled ? score : null, comment: c.comment_enabled ? comment : null });
  });
  if (Object.keys(fields).length === 0 && rows.length !== peer.criteria.length) fields.scores = 'peer.validation.criteriaIncomplete';
  if (Object.keys(fields).length > 0) return { ok: false, code: 'common.errValidation', fields };
  return {
    ok: true,
    targetKey,
    targetGroupId: peer.mode === 'inter' ? (input.targetGroupId ?? null) : null,
    targetUserId: peer.mode === 'intra' ? (input.targetUserId ?? null) : null,
    rows,
  };
}

// ── views ─────────────────────────────────────────────────
export interface PeerTargetView {
  group_id: string;
  group_name: string;
  opened_at: number;
}

export function targetViews(c: ActivityConfig, open: readonly PeerTargetRow[]): PeerTargetView[] {
  const names = new Map((c.groups ?? []).map((g) => [g.id, g.name]));
  return open.map((t) => ({ group_id: t.group_id, group_name: names.get(t.group_id) ?? '', opened_at: t.opened_at }));
}

/** Criteria as everyone may see them (needed to render the sliders). */
export const publicCriteria = (c: ActivityConfig) => peerOf(c).criteria;

/** `peer.targets` payload (SDD §9.4): the groups reviewable right now. */
export function targetsEvent(unit: UnitRow, c: ActivityConfig, open: readonly PeerTargetRow[]) {
  const targets = targetViews(c, open);
  return {
    activity_id: unit.unit_id,
    run_no: unit.run_no,
    mode: peerOf(c).mode,
    group_ids: targets.map((t) => t.group_id),
    targets,
  };
}

// ── D1 → DO (re-open hydrate, adopt) ──────────────────────
export async function hydratePeerReviews(d1: Hyperdrive, activityId: string, runNo: number): Promise<Omit<PeerReviewRow, 'lseq'>[]> {
  const db = createDb(d1);
  const out: Omit<PeerReviewRow, 'lseq'>[] = [];
  for (let after = ''; ;) {
    const results = await db
      .select({
        id: peerReviews.id,
        activity_id: peerReviews.activityId,
        run_no: peerReviews.runNo,
        reviewer_id: peerReviews.reviewerId,
        target_group_id: peerReviews.targetGroupId,
        target_user_id: peerReviews.targetUserId,
        criterion_id: peerReviews.criterionId,
        score: peerReviews.score,
        comment: peerReviews.comment,
        submitted_at: peerReviews.submittedAt,
        rev: peerReviews.rev,
      })
      .from(peerReviews)
      .where(and(eq(peerReviews.activityId, activityId), eq(peerReviews.runNo, runNo), gt(peerReviews.id, after)))
      .orderBy(asc(peerReviews.id))
      .limit(500);
    for (const r of results)
      out.push({ ...r, target_key: r.target_group_id !== null ? `g:${r.target_group_id}` : `u:${r.target_user_id ?? ''}` });
    if (results.length < 500) break;
    after = results.at(-1)?.id ?? '';
  }
  return out;
}

/** Criteria and mode of a peer activity from D1 (adopting a unit whose DO copy was lost). */
export const peerCriteriaStmt = (db: Database, activityId: string | SQL) =>
  db
    .select({
      id: peerCriteria.id,
      name: peerCriteria.name,
      max_score: peerCriteria.maxScore,
      descriptions_json: peerCriteria.descriptionsJson,
      rating_enabled: peerCriteria.ratingEnabled,
      comment_enabled: peerCriteria.commentEnabled,
    })
    .from(peerCriteria)
    .where(eq(peerCriteria.activityId, activityId))
    .orderBy(asc(peerCriteria.sort), asc(peerCriteria.id));

/** The definition from the criteria rows and the activity's `settings_json` peer_mode. */
export const peerConfigOf = (mode: unknown, criteria: Awaited<ReturnType<typeof peerCriteriaStmt>>): PeerConfig => ({
  mode: mode === 'intra' ? 'intra' : 'inter',
  criteria: criteria.map((r) => ({
    id: r.id,
    name: r.name,
    max_score: r.max_score,
    descriptions: r.descriptions_json === null ? null : (JSON.parse(r.descriptions_json) as string[]),
    rating_enabled: r.rating_enabled,
    comment_enabled: r.comment_enabled,
  })),
});

export async function loadPeerConfig(d1: Hyperdrive, activityId: string): Promise<PeerConfig> {
  const db = createDb(d1);
  const [criteria, act] = await runBatch(db, [
    peerCriteriaStmt(db, activityId),
    db
      .select({ mode: sql<string | null>`${jsonField(activities.settingsJson, 'peer_mode')}` })
      .from(activities)
      .where(eq(activities.id, activityId)),
  ]);
  return peerConfigOf(act[0]?.mode, criteria);
}
