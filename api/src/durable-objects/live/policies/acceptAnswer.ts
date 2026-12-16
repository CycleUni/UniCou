/**
 * Answer acceptance (SDD §10.4) — pure. Time is the DO clock (C-SYS-03); the 1.5 s grace only absorbs
 * network latency on the *receive* time and never extends the displayed countdown.
 * Idempotency and persistence are the caller's job; this decides accept/reject and correctness.
 */
import { POLICY } from '../../../lib/policy';
import type { ActivityConfig } from '../units/activity';
import type { Phase } from './checkIn';
import { choiceCorrectness } from './choice';
import { matchTextKey } from './exam';
import { drawValues, itemSeed } from './numeric';
import { checkOrder } from './ordering';
import { markSpecAnswer } from './questionTypes';

export { choiceCorrectness };

export type Answer =
  | { options: string[] }
  | { text: string }
  | { file_id: string; note?: string | undefined }
  | { other: string }
  | { point: { x: number; y: number } }
  | { number: number }
  | { order: string[]; unsure?: string | undefined };

export type Verdict =
  | { ok: true; answerJson: string; isCorrect: number | null }
  | {
      ok: false;
      code:
        | 'live.errClosed'
        | 'live.errTimeUp'
        | 'live.errAlreadyAnswered'
        | 'live.errInvalidAnswer'
        | 'live.errNoGroup'
        | 'exam.errAppUpdateRequired';
      field?: string;
      /** i18n key for `field` (default live.validation.invalidAnswer). */
      reason?: string;
    };

/** Who answers (SDD §10.4 rule 4): `u:<user>` individually, `g:<group>` from the run's snapshot (D-14). */
export type Respondent = { key: string; groupId: string | null };

export function respondentOf(config: Pick<ActivityConfig, 'answer_mode' | 'groups'>, userId: string): Respondent | null {
  if (config.answer_mode !== 'group') return { key: `u:${userId}`, groupId: null };
  const g = (config.groups ?? []).find((x) => x.user_ids.includes(userId));
  return g === undefined ? null : { key: `g:${g.id}`, groupId: g.id };
}

/** Items whose answer is an uploaded image plus an optional note (T-QST-08). */
export const takesImage = (item: { type: string; require_image?: boolean | undefined }) =>
  item.type === 'image' || item.require_image === true;

export function acceptAnswer(input: {
  phase: Phase;
  now: number;
  endsAt: number | null;
  effectiveEndAt: number | null;
  closeReason: string | null;
  config: ActivityConfig;
  itemId: string;
  answer: Answer;
  alreadyAnswered: boolean;
  /** Rule 4: a group activity and the actor is in no snapshotted group. */
  noGroup?: boolean;
  /**
   * Image answers: file ids the Worker found to be the actor's own committed `answer_image` uploads in
   * this course (SDD §13.1). Checked here so the verdict stays pure and the DO never awaits D1 mid-accept.
   */
  usableFiles?: ReadonlySet<string>;
  /** Numeric items (P1-6): `valueSeed` of whoever is answering. */
  seed?: string;
}): Verdict {
  const grace = POLICY.LIVE_SUBMIT_GRACE_MS;
  const { phase, now } = input;
  // 1 + 2: open window
  if (phase !== 'open' && phase !== 'closing') return { ok: false, code: 'live.errClosed' };
  if (input.endsAt !== null && now > input.endsAt + grace) return { ok: false, code: 'live.errTimeUp' };
  if (phase === 'closing' && (input.effectiveEndAt === null || now > input.effectiveEndAt + grace)) {
    return { ok: false, code: input.closeReason === 'timer' ? 'live.errTimeUp' : 'live.errClosed' };
  }
  // (3 idempotency is the caller's)
  // 4: group activities need a snapshotted group (D-14)
  if (input.noGroup === true) return { ok: false, code: 'live.errNoGroup' };
  // 5: one answer unless revising is allowed
  if (input.alreadyAnswered && !input.config.allow_revise) return { ok: false, code: 'live.errAlreadyAnswered' };
  // Once the key is shown to them (revealed), an answer can no longer change.
  if (input.alreadyAnswered && input.config.revealed) return { ok: false, code: 'live.errAlreadyAnswered' };

  // 6: shape
  const item = input.config.items.find((i) => i.id === input.itemId);
  if (item === undefined) return { ok: false, code: 'live.errInvalidAnswer', field: 'item_id' };
  if (takesImage(item)) {
    if (!('file_id' in input.answer))
      return { ok: false, code: 'live.errInvalidAnswer', field: 'answer', reason: 'live.validation.imageRequired' };
    if (!(input.usableFiles?.has(input.answer.file_id) ?? false))
      return { ok: false, code: 'live.errInvalidAnswer', field: 'answer.file_id', reason: 'live.validation.imageNotUsable' };
    const note = (input.answer.note ?? '').trim();
    if (Array.from(note).length > item.max_chars) return { ok: false, code: 'live.errInvalidAnswer', field: 'answer.note' };
    return { ok: true, answerJson: JSON.stringify({ file_id: input.answer.file_id, note }), isCorrect: null };
  }
  if ('file_id' in input.answer) return { ok: false, code: 'live.errInvalidAnswer', field: 'answer' };
  if (item.type === 'hotspot') {
    // An App that does not know the type shows a text box: tell its user to update (SDD §22.53.4).
    if ('text' in input.answer) return { ok: false, code: 'exam.errAppUpdateRequired' };
    if (!('point' in input.answer)) return { ok: false, code: 'live.errInvalidAnswer', field: 'answer' };
    const round = (n: number) => Math.round(n * 10_000) / 10_000;
    const answerJson = JSON.stringify({ point: { x: round(input.answer.point.x), y: round(input.answer.point.y) } });
    const ok = markSpecAnswer(item, answerJson);
    return { ok: true, answerJson, isCorrect: ok === null ? null : Number(ok) };
  }
  if (item.type === 'numeric') {
    if ('text' in input.answer) return { ok: false, code: 'exam.errAppUpdateRequired' };
    if (!('number' in input.answer) || item.numeric == null || input.seed === undefined)
      return { ok: false, code: 'live.errInvalidAnswer', field: 'answer' };
    // The values they were given travel with the answer (audit, and marking it again).
    const vars = drawValues(item.numeric, itemSeed(input.seed, item.id));
    const answerJson = JSON.stringify({ number: input.answer.number, vars });
    return { ok: true, answerJson, isCorrect: Number(markSpecAnswer(item, answerJson)) };
  }
  if (item.type === 'ordering') {
    if ('text' in input.answer) return { ok: false, code: 'exam.errAppUpdateRequired' };
    const order = 'order' in input.answer && item.ordering != null ? checkOrder(item.ordering, input.answer) : null;
    if (order === null) return { ok: false, code: 'live.errInvalidAnswer', field: 'answer' };
    // Formative only (SDD §22.59): never right or wrong, so it reaches no correct rate, grade book or review.
    return { ok: true, answerJson: JSON.stringify(order), isCorrect: null };
  }
  if (item.type === 'text') {
    if (!('text' in input.answer)) return { ok: false, code: 'live.errInvalidAnswer', field: 'answer' };
    const text = input.answer.text.trim();
    // Count code points, not UTF-16 units (D-02: 1,000 characters).
    if (text.length === 0 || Array.from(text).length > item.max_chars)
      return { ok: false, code: 'live.errInvalidAnswer', field: 'answer.text' };
    // T-EXAM-07: a keyed exam text item is marked right or wrong now (null = no key, outside the correct rate).
    const keyed = matchTextKey(item.correct_text, text);
    return { ok: true, answerJson: JSON.stringify({ text }), isCorrect: keyed === null ? null : keyed ? 1 : 0 };
  }
  if ('other' in input.answer) {
    // T-QST-13: "Other" of a single-choice item that allows it; stored as no option plus the free answer.
    if (item.type !== 'single' || item.allow_other !== true)
      return { ok: false, code: 'live.errInvalidAnswer', field: 'answer', reason: 'live.validation.otherNotAllowed' };
    const other = input.answer.other.trim();
    if (other.length === 0 || Array.from(other).length > POLICY.OTHER_TEXT_MAX_CHARS)
      return { ok: false, code: 'live.errInvalidAnswer', field: 'answer.other', reason: 'live.validation.otherText' };
    // Never correct: 0 when the item has a key, otherwise null (outside the correct-rate denominator).
    const isCorrect = item.options.some((o) => o.is_correct) ? 0 : null;
    return { ok: true, answerJson: JSON.stringify({ options: [], other }), isCorrect };
  }
  if (!('options' in input.answer)) return { ok: false, code: 'live.errInvalidAnswer', field: 'answer' };
  const chosen = [...new Set(input.answer.options)];
  const valid = new Set(item.options.map((o) => o.id));
  if (chosen.length !== input.answer.options.length || chosen.some((id) => !valid.has(id)))
    return { ok: false, code: 'live.errInvalidAnswer', field: 'answer.options' };
  if (item.type === 'single' && chosen.length !== 1) return { ok: false, code: 'live.errInvalidAnswer', field: 'answer.options' };

  // 7: correctness — only if the item has a key; otherwise null (excluded from the correct-rate denominator).
  const isCorrect = choiceCorrectness(
    chosen,
    item.options.filter((o) => o.is_correct).map((o) => o.id),
    item.type === 'single',
  );
  return { ok: true, answerJson: JSON.stringify({ options: chosen.sort() }), isCorrect };
}
