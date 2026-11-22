/**
 * Peer review results (T-PEER-04) — pure. Per target: per-criterion average, count and score distribution,
 * the total (sum of the criterion averages), comments, and a competition rank (1, 2, 2, 4) by total;
 * targets nobody rated rank last with `rank: null`. Inter mode ranks groups; intra mode ranks members.
 */
import type { LivePeerReview } from '../../durable-objects/live/CourseLive';
import type { LiveGroup } from '../../durable-objects/live/units/activity';
import type { PeerConfig, PeerCriterion, PeerMode } from '../../durable-objects/live/units/peer';

export interface PeerCriterionResult {
  criterion_id: string;
  /** Mean score rounded to 2 decimals; null when nobody scored it (or rating is off). */
  avg: number | null;
  count: number;
  /** distribution[k] = how many gave score k + 1 (length max_score; empty when rating is off). */
  distribution: number[];
}

export interface PeerComment {
  criterion_id: string;
  comment: string;
  submitted_at: number;
  /** Absent for anonymous activities or when hide_reviewers is set. */
  reviewer_id?: string;
  reviewer_name?: string | null;
}

export interface PeerTargetResult {
  target_type: 'group' | 'user';
  group_id: string;
  group_name: string;
  /** Intra mode only. */
  user_id?: string;
  display_name?: string | null;
  rank: number | null;
  reviewer_count: number;
  total_avg: number | null;
  criteria: PeerCriterionResult[];
  comments: PeerComment[];
}

export interface PeerResults {
  activity_id: string;
  run_no: number;
  mode: PeerMode;
  source: 'live' | 'd1' | 'none';
  phase: string;
  anonymous: boolean;
  criteria: PeerCriterion[];
  /** Groups reviewable right now (live only; empty once stopped). */
  current_targets: { group_id: string; group_name: string; opened_at: number }[];
  reviewer_count: number;
  targets: PeerTargetResult[];
}

const round2 = (n: number) => Math.round(n * 100) / 100;

export function computePeerResults(input: {
  activityId: string;
  runNo: number;
  source: 'live' | 'd1' | 'none';
  phase: string;
  anonymous: boolean;
  showReviewers: boolean;
  config: PeerConfig;
  groups: readonly LiveGroup[];
  reviews: readonly LivePeerReview[];
  names: ReadonlyMap<string, string>;
  targets: { group_id: string; group_name: string; opened_at: number }[];
}): PeerResults {
  const { config, groups, reviews } = input;
  type Slot = { base: Omit<PeerTargetResult, 'rank' | 'reviewer_count' | 'total_avg' | 'criteria' | 'comments'>; rows: LivePeerReview[] };
  const slots = new Map<string, Slot>();
  for (const g of groups) {
    if (config.mode === 'inter') slots.set(`g:${g.id}`, { base: { target_type: 'group', group_id: g.id, group_name: g.name }, rows: [] });
    else
      for (const u of g.user_ids)
        slots.set(`u:${u}`, {
          base: { target_type: 'user', group_id: g.id, group_name: g.name, user_id: u, display_name: input.names.get(u) ?? null },
          rows: [],
        });
  }
  for (const r of reviews) {
    const key = r.target_group_id !== null ? `g:${r.target_group_id}` : `u:${r.target_user_id ?? ''}`;
    slots.get(key)?.rows.push(r);
  }
  const rated = config.criteria.filter((c) => c.rating_enabled);
  const targets: PeerTargetResult[] = [...slots.values()].map(({ base, rows }) => {
    const criteria = config.criteria.map((c): PeerCriterionResult => {
      const scores = rows.filter((r) => r.criterion_id === c.id && r.score !== null).map((r) => r.score ?? 0);
      const distribution = c.rating_enabled ? Array.from({ length: c.max_score }, () => 0) : [];
      for (const s of scores) if (s >= 1 && s <= distribution.length) distribution[s - 1] = (distribution[s - 1] ?? 0) + 1;
      return {
        criterion_id: c.id,
        avg: scores.length === 0 ? null : round2(scores.reduce((a, b) => a + b, 0) / scores.length),
        count: scores.length,
        distribution,
      };
    });
    const avgs = criteria.filter((c) => rated.some((r) => r.id === c.criterion_id) && c.avg !== null).map((c) => c.avg ?? 0);
    const comments = rows
      .filter((r) => r.comment !== null && r.comment !== '')
      .map((r): PeerComment => ({
        criterion_id: r.criterion_id,
        comment: r.comment ?? '',
        submitted_at: r.submitted_at,
        ...(input.showReviewers ? { reviewer_id: r.reviewer_id, reviewer_name: input.names.get(r.reviewer_id) ?? null } : {}),
      }));
    return {
      ...base,
      rank: null,
      reviewer_count: new Set(rows.map((r) => r.reviewer_id)).size,
      total_avg: avgs.length === 0 ? null : round2(avgs.reduce((a, b) => a + b, 0)),
      criteria,
      comments,
    };
  });
  targets.sort((a, b) => {
    if (a.total_avg === null || b.total_avg === null) return a.total_avg === null ? (b.total_avg === null ? 0 : 1) : -1;
    return b.total_avg - a.total_avg;
  });
  targets.forEach((t, i) => {
    if (t.total_avg === null) return;
    const prev = targets[i - 1];
    t.rank = prev !== undefined && prev.total_avg === t.total_avg ? prev.rank : i + 1;
  });
  return {
    activity_id: input.activityId,
    run_no: input.runNo,
    mode: config.mode,
    source: input.source,
    phase: input.phase,
    anonymous: input.anonymous,
    criteria: config.criteria,
    current_targets: input.targets,
    reviewer_count: new Set(reviews.map((r) => r.reviewer_id)).size,
    targets,
  };
}
