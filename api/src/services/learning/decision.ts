/**
 * What to do after a choice question (SDD §22.57.2; P1-30), as fixed rules over class totals: decision D1 of
 * docs/08-agent-task-specs-live.md, thresholds `global_v1`. Pure. Every comparison is done on integers so the
 * boundaries are exact.
 */

export interface Thresholds {
  version: string;
  /** Percent right below which the idea is explained again; above `high` the class moves on. */
  low: number;
  high: number;
  /** Percent of answers on one wrong option from which it is called out. */
  cluster: number;
}

export const GLOBAL_V1: Thresholds = { version: 'global_v1', low: 35, high: 70, cluster: 25 };
/** Computed alongside and only written down. */
export const SHADOW_EXPLORE: Thresholds = { version: 'explore_v1', low: 30, high: 65, cluster: 30 };
export const SHADOW_STRICT: Thresholds = { version: 'strict_v1', low: 40, high: 75, cluster: 20 };

/** Participation gates, the same for every set of thresholds. */
export const MIN_ANSWERED = 12;
const MEDIUM_FROM = 15;
const HIGH_FROM = 30;
const NONRESPONSE_WARN = 20;
const NONRESPONSE_BLOCK = 40;

/** A verification question repaired the idea: this share right, and the original wrong idea below this share. */
const REPAIRED_CORRECT = 70;
const REPAIRED_CLUSTER = 15;

export type Recommendation = 'advance' | 'discuss' | 'reteach' | 'insufficient';
export type CardConfidence = 'high' | 'medium' | 'low' | 'insufficient';

export interface DecisionInput {
  /** Students who joined this question: connected or answered. */
  eligible: number;
  answered: number;
  correct: number;
  options: readonly { id: string; correct: boolean; count: number }[];
}

export interface Decision {
  recommendation: Recommendation;
  confidence: CardConfidence;
  /** Between 20% and 40% did not answer: read with care. */
  low_participation: boolean;
  /** The most chosen wrong option, if any wrong option was chosen. */
  distractor: { option_id: string; count: number } | null;
  /** That option drew at least the cluster threshold. */
  clustered: boolean;
}

export function decide(input: DecisionInput, t: Thresholds = GLOBAL_V1): Decision {
  const { answered, correct } = input;
  const eligible = Math.max(input.eligible, answered);
  const missing = eligible - answered;
  const over = (n: number, of: number, percent: number) => n * 100 > of * percent;
  const top = input.options.filter((o) => !o.correct && o.count > 0).sort((a, b) => b.count - a.count)[0];
  const distractor = top === undefined ? null : { option_id: top.id, count: top.count };
  const clustered = distractor !== null && distractor.count * 100 >= answered * t.cluster;
  const low_participation = over(missing, eligible, NONRESPONSE_WARN);
  if (answered < MIN_ANSWERED || over(missing, eligible, NONRESPONSE_BLOCK))
    return { recommendation: 'insufficient', confidence: 'insufficient', low_participation, distractor, clustered };
  const recommendation = over(correct, answered, t.high) ? 'advance' : correct * 100 >= answered * t.low ? 'discuss' : 'reteach';
  const confidence = answered < MEDIUM_FROM ? 'low' : answered >= HIGH_FROM && !low_participation ? 'high' : 'medium';
  return { recommendation, confidence, low_participation, distractor, clustered };
}

export type RepairVerdict = 'repaired' | 'not_repaired' | 'insufficient_data';

/**
 * `cluster` = answers to the verification question that chose an option carrying the original wrong idea's label;
 * null = it cannot be told (no label, or no such option there), and the share right decides alone.
 */
export function repairVerdict(answered: number, correct: number, cluster: number | null): RepairVerdict {
  if (answered < MIN_ANSWERED) return 'insufficient_data';
  const understood = correct * 100 >= answered * REPAIRED_CORRECT;
  const gone = cluster === null || cluster * 100 < answered * REPAIRED_CLUSTER;
  return understood && gone ? 'repaired' : 'not_repaired';
}
