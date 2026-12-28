/**
 * The one spaced-review schedule (SDD §22.49.6, §22.52): the review queue, the calibration page's "look again" list and
 * the daily reminder all read the same (item, due date) pairs from here.
 */
import { sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import type { Confidence } from '../../durable-objects/live/units/learning';
import { POLICY } from '../../lib/policy';
import { jsonFieldOfTyped } from '../../lib/sql';

export type ReviewReason = 'sure_wrong' | 'wrong' | 'unsure_correct';

/** The waits between successive right answers; past the last the question is learned. */
const STEPS: readonly number[] = [POLICY.REVIEW_SURE_WRONG_AFTER, POLICY.REVIEW_UNSURE_CORRECT_AFTER, POLICY.REVIEW_LAST_AFTER];

export interface Schedule {
  /** Which of the waits leads to `due_at`. */
  step: number;
  /** null = learned. */
  due_at: number | null;
}

/** What a class answer puts in the queue: every mistake after a day, a doubted right answer after three; else nothing. */
export function firstSchedule(a: {
  correct: boolean;
  confidence?: Confidence | undefined;
  submitted_at: number;
}): (Schedule & { reason: ReviewReason; due_at: number }) | null {
  const reason: ReviewReason | null = !a.correct
    ? a.confidence === 'sure'
      ? 'sure_wrong'
      : 'wrong'
    : a.confidence === 'unsure' || a.confidence === 'guess'
      ? 'unsure_correct'
      : null;
  if (reason === null) return null;
  const step = reason === 'unsure_correct' ? 1 : 0;
  return { reason, step, due_at: a.submitted_at + (STEPS[step] as number) };
}

/** `firstSchedule(…).due_at` in SQL, NULL where it answers null: for counting a whole history without reading it. */
export function firstDueAt(a: { correct: SQLWrapper; answerJson: SQLWrapper; submittedAt: SQLWrapper }): SQL {
  return sql`CASE
    WHEN ${a.correct} <> 1 THEN ${a.submittedAt} + ${POLICY.REVIEW_SURE_WRONG_AFTER}
    WHEN ${jsonFieldOfTyped(a.answerJson, 'confidence')} IN ('unsure', 'guess') THEN ${a.submittedAt} + ${POLICY.REVIEW_UNSURE_CORRECT_AFTER}
  END`;
}

/** After reviewing: right moves one step further out (past the last = learned), wrong starts over. */
export function afterReview(step: number, correct: boolean, at: number): Schedule {
  const next = correct ? step + 1 : 0;
  const wait = STEPS[next];
  return { step: next, due_at: wait === undefined ? null : at + wait };
}
