/**
 * Confidence and the two-round peer-instruction flow (SDD §22.49). Pure: everything is carried inside an answer's
 * `answer_json`, so flushing, re-opening and account merges move it along with the answer, without new columns.
 *
 *   {options, confidence?}                            one round
 *   {options, confidence?, first}                     discussion started, not voted again (the vote stands)
 *   {options, confidence?, first, revoted: true}      voted again; `first` is the round-1 vote
 *
 * `confidence` and `first` are never part of a per-answer response to staff: they only leave as class totals.
 */
export const CONFIDENCE_LEVELS = ['sure', 'unsure', 'guess'] as const;
export type Confidence = (typeof CONFIDENCE_LEVELS)[number];

export interface Choice {
  options?: string[];
  other?: string;
  confidence?: Confidence;
}

export interface LearningAnswer extends Choice {
  /** SDD §22.54.3: why, in the student's words. */
  reason?: string;
  first?: Choice;
  revoted?: boolean;
}

/** Present on a live config once the teacher started the discussion; voting reopens at `discussion_ends_at`. */
export interface TwoRound {
  discussion_ends_at: number;
}

export const parseAnswer = (json: string): LearningAnswer => JSON.parse(json) as LearningAnswer;

/** Two rounds and confidence need one choice question answered by each student on their own. */
export function supportsLearning(c: {
  kind: string;
  answer_mode?: string | undefined;
  items: readonly { type: string; require_image?: boolean | undefined }[];
}): boolean {
  const [item, more] = c.items;
  return (
    (c.kind === 'question' || c.kind === 'quick') &&
    (c.answer_mode ?? 'individual') === 'individual' &&
    item !== undefined &&
    more === undefined &&
    (item.type === 'single' || item.type === 'multi') &&
    item.require_image !== true
  );
}

/** The discussion started: what is stored now becomes the round-1 vote (a re-opened run starts a fresh pair). */
export function markFirst(answerJson: string): string {
  const { first: _f, revoted: _r, ...vote } = parseAnswer(answerJson);
  return JSON.stringify({ ...vote, first: vote });
}

/** Round 2 is open and this student's round-1 vote has not been replaced yet. */
export const awaitsRevote = (answerJson: string): boolean => {
  const a = parseAnswer(answerJson);
  return a.first !== undefined && a.revoted !== true;
};

/** The answer to store: the accepted vote plus its confidence and, in round 2, the round-1 vote it replaces. */
export function storedAnswer(acceptedJson: string, confidence: Confidence | undefined, previousJson: string | null): string {
  const first = previousJson === null ? undefined : parseAnswer(previousJson).first;
  if (confidence === undefined && first === undefined) return acceptedJson;
  return JSON.stringify({
    ...(JSON.parse(acceptedJson) as object),
    ...(confidence !== undefined ? { confidence } : {}),
    ...(first !== undefined ? { first, revoted: true } : {}),
  });
}

/** An answer as API output: without the confidence, reason and round-1 vote kept next to it. */
export function withoutLearning<T extends object>(answer: T): T {
  const { confidence: _c, reason: _w, first: _f, revoted: _r, ...rest } = answer as T & LearningAnswer;
  return rest as T;
}
