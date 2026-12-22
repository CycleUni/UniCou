/**
 * Class totals for peer instruction, transfer checks and confidence calibration (SDD §22.49). Pure counting over stored
 * answers; nothing here returns who gave which answer.
 */
import { choiceCorrectness } from '../../durable-objects/live/policies/acceptAnswer';
import { CONFIDENCE_LEVELS, parseAnswer, type Choice, type Confidence } from '../../durable-objects/live/units/learning';
import { POLICY } from '../../lib/policy';

export interface LearningRow {
  respondent_key: string;
  answer_json: string;
  is_correct: number | null;
}

export interface LearningItem {
  id: string;
  options: { id: string; is_correct: boolean }[];
}

export type Quadrant = 'sure_correct' | 'sure_wrong' | 'unsure_correct' | 'unsure_wrong';

/** High confidence is `sure`; `unsure` and `guess` are both low. */
export const quadrantOf = (confidence: Confidence, correct: boolean): Quadrant =>
  `${confidence === 'sure' ? 'sure' : 'unsure'}_${correct ? 'correct' : 'wrong'}`;

export interface ConfidenceSummary {
  /** Answers that carry a confidence level. */
  answered: number;
  /** `correct` counts only answers to a question with a key (`keyed`), for a calibration curve. */
  levels: { level: Confidence; answered: number; keyed: number; correct: number }[];
  quadrants: Record<Quadrant, number>;
}

export function confidenceSummary(rows: readonly LearningRow[]): ConfidenceSummary {
  const levels = new Map(CONFIDENCE_LEVELS.map((level) => [level, { level, answered: 0, keyed: 0, correct: 0 }]));
  const quadrants: Record<Quadrant, number> = { sure_correct: 0, sure_wrong: 0, unsure_correct: 0, unsure_wrong: 0 };
  let answered = 0;
  for (const r of rows) {
    const c = parseAnswer(r.answer_json).confidence;
    const l = c === undefined ? undefined : levels.get(c);
    if (c === undefined || l === undefined) continue;
    answered++;
    l.answered++;
    if (r.is_correct === null) continue;
    l.keyed++;
    if (r.is_correct === 1) l.correct++;
    quadrants[quadrantOf(c, r.is_correct === 1)]++;
  }
  return { answered, levels: [...levels.values()], quadrants };
}

export interface VoteSummary {
  answered: number;
  option_counts: Record<string, number>;
  /** null = the question has no key. */
  correct_count: number | null;
}

const keyOf = (item: LearningItem) => item.options.filter((o) => o.is_correct).map((o) => o.id);
const isRight = (item: LearningItem, vote: Choice): boolean => choiceCorrectness(vote.options ?? [], keyOf(item)) === 1;

function votes(item: LearningItem, list: readonly Choice[]): VoteSummary {
  const counts: Record<string, number> = Object.fromEntries(item.options.map((o) => [o.id, 0]));
  for (const v of list) for (const id of v.options ?? []) if (id in counts) counts[id] = (counts[id] ?? 0) + 1;
  return {
    answered: list.length,
    option_counts: counts,
    correct_count: keyOf(item).length === 0 ? null : list.filter((v) => isRight(item, v)).length,
  };
}

export interface RoundSummary {
  first: VoteSummary;
  /** null while the class is still discussing. */
  second: VoteSummary | null;
  /** Students who voted again / whose answer differs from their first one. */
  revoted: number;
  changed: number;
  /** Students with both votes, by right/wrong first → second; null without a key or while discussing. */
  transitions: { right_right: number; right_wrong: number; wrong_right: number; wrong_wrong: number } | null;
}

const same = (a: Choice, b: Choice) =>
  [...(a.options ?? [])].sort().join() === [...(b.options ?? [])].sort().join() && (a.other ?? null) === (b.other ?? null);

/** A student who did not vote again keeps the first vote in the second round. */
export function roundSummary(item: LearningItem, rows: readonly LearningRow[], discussing: boolean): RoundSummary {
  const parsed = rows.map((r) => parseAnswer(r.answer_json));
  const both = parsed.flatMap((a) => (a.first === undefined ? [] : [{ first: a.first, now: a, revoted: a.revoted === true }]));
  const transitions = { right_right: 0, right_wrong: 0, wrong_right: 0, wrong_wrong: 0 };
  for (const p of both) transitions[`${isRight(item, p.first) ? 'right' : 'wrong'}_${isRight(item, p.now) ? 'right' : 'wrong'}`]++;
  return {
    first: votes(
      item,
      both.map((p) => p.first),
    ),
    second: discussing ? null : votes(item, parsed),
    revoted: both.filter((p) => p.revoted).length,
    changed: both.filter((p) => !same(p.first, p.now)).length,
    transitions: discussing || keyOf(item).length === 0 ? null : transitions,
  };
}

export type Verdict = 'understood' | 'needs_discussion' | 'understood_after_discussion' | 'not_understood' | 'insufficient_data';

/** Understood by all / understood after discussion / still not understood after discussion, from the share answering right in each round. null = no key. */
export function verdictOf(first: VoteSummary, second: VoteSummary | null): Verdict | null {
  if (first.correct_count === null) return null;
  if (first.answered < POLICY.PEER_MIN_FOR_VERDICT) return 'insufficient_data';
  const understands = (v: VoteSummary) => (v.correct_count ?? 0) >= v.answered * POLICY.PEER_UNDERSTOOD_AT;
  if (understands(first)) return 'understood';
  if (second === null) return 'needs_discussion';
  return understands(second) ? 'understood_after_discussion' : 'not_understood';
}

export const currentVotes = (item: LearningItem, rows: readonly LearningRow[]): VoteSummary =>
  votes(
    item,
    rows.map((r) => parseAnswer(r.answer_json)),
  );

export interface TransferSummary {
  /** Students who answered both questions (and, with two rounds, voted in the first). */
  matched: number;
  first_correct: number | null;
  second_correct: number;
  transfer_correct: number;
  /** Conformity risk: of those right after discussion, how many got the new question wrong. */
  conformity: { base: number; wrong: number };
  /** The same among those who went from wrong to right; null with one round. */
  gained: { base: number; wrong: number } | null;
}

/** First vote → second vote → the transfer question, over the same students. */
export function transferSummary(item: LearningItem, source: readonly LearningRow[], transfer: readonly LearningRow[]): TransferSummary {
  const after = new Map(transfer.filter((r) => r.is_correct !== null).map((r) => [r.respondent_key, r.is_correct === 1]));
  const twoRounds = source.some((r) => parseAnswer(r.answer_json).first !== undefined);
  const out = { matched: 0, first: 0, second: 0, transfer: 0, conformity: { base: 0, wrong: 0 }, gained: { base: 0, wrong: 0 } };
  for (const r of source) {
    const t = after.get(r.respondent_key);
    const a = parseAnswer(r.answer_json);
    if (t === undefined || (twoRounds && a.first === undefined)) continue;
    const second = isRight(item, a);
    const first = a.first === undefined ? null : isRight(item, a.first);
    out.matched++;
    if (first === true) out.first++;
    if (second) out.second++;
    if (t) out.transfer++;
    if (second) {
      out.conformity.base++;
      if (!t) out.conformity.wrong++;
    }
    if (second && first === false) {
      out.gained.base++;
      if (!t) out.gained.wrong++;
    }
  }
  return {
    matched: out.matched,
    first_correct: twoRounds ? out.first : null,
    second_correct: out.second,
    transfer_correct: out.transfer,
    conformity: out.conformity,
    gained: twoRounds ? out.gained : null,
  };
}
