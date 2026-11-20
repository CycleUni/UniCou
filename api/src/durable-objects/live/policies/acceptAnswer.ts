/**
 * Answer acceptance (SDD §10.4) — pure. Time is the DO clock (C-SYS-03); the 1.5 s grace only absorbs
 * network latency on the *receive* time and never extends the displayed countdown.
 * Idempotency and persistence are the caller's job; this decides accept/reject and correctness.
 */
import { POLICY } from '../../../lib/policy';
import type { ActivityConfig } from '../units/activity';
import type { Phase } from './checkIn';

export type Answer = { options: string[] } | { text: string };

export type Verdict =
  | { ok: true; answerJson: string; isCorrect: number | null }
  | { ok: false; code: 'live.errClosed' | 'live.errTimeUp' | 'live.errAlreadyAnswered' | 'live.errInvalidAnswer'; field?: string };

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
}): Verdict {
  const grace = POLICY.LIVE_SUBMIT_GRACE_MS;
  const { phase, now } = input;
  // 1 + 2: open window
  if (phase !== 'open' && phase !== 'closing') return { ok: false, code: 'live.errClosed' };
  if (input.endsAt !== null && now > input.endsAt + grace) return { ok: false, code: 'live.errTimeUp' };
  if (phase === 'closing' && (input.effectiveEndAt === null || now > input.effectiveEndAt + grace)) {
    return { ok: false, code: input.closeReason === 'timer' ? 'live.errTimeUp' : 'live.errClosed' };
  }
  // (3 idempotency and 4 groups are handled by the caller / v1.1)
  // 5: one answer unless revising is allowed
  if (input.alreadyAnswered && !input.config.allow_revise) return { ok: false, code: 'live.errAlreadyAnswered' };

  // 6: shape
  const item = input.config.items.find((i) => i.id === input.itemId);
  if (item === undefined) return { ok: false, code: 'live.errInvalidAnswer', field: 'item_id' };
  if (item.type === 'text') {
    if (!('text' in input.answer)) return { ok: false, code: 'live.errInvalidAnswer', field: 'answer' };
    const text = input.answer.text.trim();
    // Count code points, not UTF-16 units (D-02: 1,000 characters).
    if (text.length === 0 || Array.from(text).length > item.max_chars)
      return { ok: false, code: 'live.errInvalidAnswer', field: 'answer.text' };
    return { ok: true, answerJson: JSON.stringify({ text }), isCorrect: null };
  }
  if (!('options' in input.answer)) return { ok: false, code: 'live.errInvalidAnswer', field: 'answer' };
  const chosen = [...new Set(input.answer.options)];
  const valid = new Set(item.options.map((o) => o.id));
  if (chosen.length !== input.answer.options.length || chosen.some((id) => !valid.has(id)))
    return { ok: false, code: 'live.errInvalidAnswer', field: 'answer.options' };
  if (item.type === 'single' && chosen.length !== 1) return { ok: false, code: 'live.errInvalidAnswer', field: 'answer.options' };

  // 7: correctness — only if the item has a key; otherwise null (excluded from the correct-rate denominator).
  const correct = item.options.filter((o) => o.is_correct).map((o) => o.id);
  const isCorrect = correct.length === 0 ? null : Number(correct.length === chosen.length && correct.every((id) => chosen.includes(id)));
  return { ok: true, answerJson: JSON.stringify({ options: chosen.sort() }), isCorrect };
}
