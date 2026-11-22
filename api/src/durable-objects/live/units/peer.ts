/**
 * Peer review unit (M5-B07; T-PEER-01～04, S-PEER-01～02; SDD §10.3). A `peer` activity is an ordinary
 * activity unit (same phases, outbox and D1 status row) whose accepted writes are reviews instead of
 * answers. Flush steps: peer_targets → peer_reviews → verify (counts + rev sum of the run's reviews).
 */
import { POLICY } from '../../../lib/policy';
import type { Phase } from '../policies/checkIn';
import type { Store, UnitRow } from '../store';
import type { FlushRow, UnitAdapter } from './adapter';
import { activityAdapter, type ActivityConfig, type LiveGroup } from './activity';
import { PeerStore, type PeerReviewRow, type PeerTargetRow } from './peerStore';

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
function targetsStmt(db: D1Database, unit: UnitRow, rows: readonly PeerTargetRow[]): D1PreparedStatement {
  // Targets still open when the activity stopped close at its effective end.
  return db
    .prepare(
      `INSERT INTO peer_targets (activity_id, run_no, group_id, opened_at, closed_at)
       SELECT ?1, ?2, json_extract(j.value, '$.g'), json_extract(j.value, '$.o'), COALESCE(json_extract(j.value, '$.c'), ?3)
         FROM json_each(?4) AS j WHERE true
       ON CONFLICT (activity_id, group_id, opened_at) DO UPDATE SET closed_at = excluded.closed_at`,
    )
    .bind(
      unit.unit_id,
      unit.run_no,
      unit.effective_end_at ?? unit.sealed_at ?? unit.opened_at,
      JSON.stringify(rows.map((r) => ({ g: r.group_id, o: r.opened_at, c: r.closed_at }))),
    );
}

function reviewsStmt(db: D1Database, unit: UnitRow, rows: readonly PeerReviewRow[]): D1PreparedStatement {
  return db
    .prepare(
      `INSERT INTO peer_reviews (id, activity_id, run_no, reviewer_id, target_group_id, target_user_id, criterion_id, score, comment, submitted_at, rev)
       SELECT json_extract(j.value, '$.id'), ?1, ?2, json_extract(j.value, '$.r'), json_extract(j.value, '$.tg'), json_extract(j.value, '$.tu'),
              json_extract(j.value, '$.c'), json_extract(j.value, '$.s'), json_extract(j.value, '$.m'), json_extract(j.value, '$.at'),
              json_extract(j.value, '$.rev')
         FROM json_each(?3) AS j WHERE true
       ON CONFLICT (id) DO UPDATE SET score = excluded.score, comment = excluded.comment, submitted_at = excluded.submitted_at, rev = excluded.rev
       WHERE excluded.rev > peer_reviews.rev`,
    )
    .bind(
      unit.unit_id,
      unit.run_no,
      JSON.stringify(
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
      ),
    );
}

/**
 * SDD §10.3.5 for peer reviews: `closed` only if D1 holds exactly the sealed review rows (count, rev sum,
 * distinct reviewers). response_count = review rows, submission_count = reviewers. Peer reviews are not
 * part of course statistics (stats exclude kind = 'peer'), so stats_rev is left alone.
 */
function verifyStmts(db: D1Database, unit: UnitRow, _courseId: string, now: number): D1PreparedStatement[] {
  const c = JSON.parse(unit.config_json) as ActivityConfig;
  return [
    db
      .prepare(
        `UPDATE activities SET status = 'closed', closed_at = ?1, flushed_at = ?2, status_changed_at = ?2, response_count = ?3, submission_count = ?4,
                close_reason = COALESCE(close_reason, ?5), allow_revise = ?6, show_names = ?7, ends_at = ?8
          WHERE id = ?9 AND run_no = ?10 AND status IN ('closing', 'flushing', 'flush_failed')
            AND (SELECT COUNT(*) FROM peer_reviews WHERE activity_id = ?9 AND run_no = ?10) = ?3
            AND (SELECT COALESCE(SUM(rev), 0) FROM peer_reviews WHERE activity_id = ?9 AND run_no = ?10) = ?11
            AND (SELECT COUNT(DISTINCT reviewer_id) FROM peer_reviews WHERE activity_id = ?9 AND run_no = ?10) = ?4`,
      )
      .bind(
        unit.effective_end_at,
        now,
        unit.sealed_count,
        unit.sealed_sub_count,
        unit.close_reason,
        Number(c.allow_revise),
        Number(c.show_names),
        unit.ends_at,
        unit.unit_id,
        unit.run_no,
        unit.sealed_rev_sum,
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
export async function hydratePeerReviews(db: D1Database, activityId: string, runNo: number): Promise<Omit<PeerReviewRow, 'lseq'>[]> {
  const out: Omit<PeerReviewRow, 'lseq'>[] = [];
  for (let after = ''; ;) {
    const { results } = await db
      .prepare(
        `SELECT id, activity_id, run_no, reviewer_id, target_group_id, target_user_id, criterion_id, score, comment, submitted_at, rev
           FROM peer_reviews WHERE activity_id = ? AND run_no = ? AND id > ? ORDER BY id LIMIT 500`,
      )
      .bind(activityId, runNo, after)
      .all<Omit<PeerReviewRow, 'lseq' | 'target_key'>>();
    for (const r of results)
      out.push({ ...r, target_key: r.target_group_id !== null ? `g:${r.target_group_id}` : `u:${r.target_user_id ?? ''}` });
    if (results.length < 500) break;
    after = results.at(-1)?.id ?? '';
  }
  return out;
}

/** Criteria and mode of a peer activity from D1 (adopting a unit whose DO copy was lost). */
export async function loadPeerConfig(db: D1Database, activityId: string): Promise<PeerConfig> {
  const [crit, act] = await db.batch([
    db
      .prepare(
        `SELECT id, name, max_score, descriptions_json, rating_enabled, comment_enabled FROM peer_criteria WHERE activity_id = ? ORDER BY sort, id`,
      )
      .bind(activityId),
    db.prepare(`SELECT json_extract(settings_json, '$.peer_mode') AS mode FROM activities WHERE id = ?`).bind(activityId),
  ]);
  const mode = (act?.results[0] as { mode: string | null } | undefined)?.mode === 'intra' ? 'intra' : 'inter';
  return {
    mode,
    criteria: (
      (crit?.results ?? []) as {
        id: string;
        name: string;
        max_score: number;
        descriptions_json: string | null;
        rating_enabled: number;
        comment_enabled: number;
      }[]
    ).map((r) => ({
      id: r.id,
      name: r.name,
      max_score: r.max_score,
      descriptions: r.descriptions_json === null ? null : (JSON.parse(r.descriptions_json) as string[]),
      rating_enabled: r.rating_enabled === 1,
      comment_enabled: r.comment_enabled === 1,
    })),
  };
}
