/** SDD §22.58: retroactive corrections of a closed exam. Which key field applies depends on the item's type. */
import * as z from 'zod';
import { textKeyAnswers } from '../durable-objects/live/policies/exam';
import { POLICY } from '../lib/policy';
import { uuid } from './common';
import { APPEAL_CATEGORIES } from '../db/regrade';
import { hotspotInput } from './questionTypes';

const BAD = 'exam.validation.correctionKey';

const keyFields = {
  /** single / multi: the correct options (set_key), or the ones also accepted (add_accepted, single only). */
  option_ids: z.array(uuid, BAD).min(1, BAD).max(100, BAD).optional(),
  /** text: accepted answers, one per line. */
  correct_text: z
    .string(BAD)
    .max(POLICY.TEXT_KEY_MAX_CHARS, 'exam.validation.keyTooLong')
    .refine((s) => textKeyAnswers(s).length <= POLICY.TEXT_KEY_ANSWERS_MAX, 'exam.validation.keyTooManyAnswers')
    .optional(),
  /** hotspot: the correct regions (set_key), or more of them (add_accepted). The image's aspect never changes. */
  hotspot: z
    .strictObject(
      {
        regions: hotspotInput.shape.regions.unwrap().min(1, BAD),
        tolerance: z.number(BAD).min(0, BAD).max(POLICY.HOTSPOT_TOLERANCE_MAX, BAD).optional(),
      },
      BAD,
    )
    .optional(),
  /** numeric: only how the answer is computed and judged; the variables students were given never change. */
  numeric: z
    .strictObject(
      {
        formula: z.string(BAD).trim().min(1, BAD).max(POLICY.NUMERIC_FORMULA_MAX_CHARS, BAD),
        tolerance: z.strictObject({ mode: z.enum(['abs', 'rel'], BAD), value: z.number(BAD).min(0, BAD).max(1e9, BAD) }, BAD),
      },
      BAD,
    )
    .optional(),
};

export const correctionChange = z.discriminatedUnion(
  'op',
  [
    z.strictObject({ op: z.literal('set_key'), ...keyFields }, BAD),
    z.strictObject({ op: z.literal('add_accepted'), ...keyFields }, BAD),
    z.strictObject({ op: z.literal('full_credit') }, BAD),
  ],
  BAD,
);
export type CorrectionChange = z.output<typeof correctionChange>;

const proposal = {
  change: correctionChange,
  /** Hand-graded answers (response ids) the teacher chose to replace with the corrected automatic score. */
  override_manual: z.array(uuid, BAD).max(2000, BAD).default([]),
};

export const correctionPreviewBody = z.strictObject(proposal);

export const correctionApplyBody = z.strictObject({
  ...proposal,
  /** Shown to the students whose score changed. */
  reason: z
    .string('exam.validation.correctionReason')
    .trim()
    .min(1, 'exam.validation.correctionReason')
    .max(200, 'exam.validation.correctionReason'),
  /** The preview's fingerprint of the answers, grades and roster freeze. */
  digest: z.string('exam.errCorrectionStale').min(1).max(128),
  acknowledge_frozen: z.boolean(BAD).optional(),
});
export type CorrectionPreviewInput = z.output<typeof correctionPreviewBody>;
export type CorrectionApplyInput = z.output<typeof correctionApplyBody>;

// ── appeals (SDD §22.58.7) ──
const appealText = z.string().trim().min(POLICY.EXAM_APPEAL_MIN_CHARS).max(POLICY.EXAM_APPEAL_MAX_CHARS);

export const appealBody = z.strictObject({ category: z.enum(APPEAL_CATEGORIES), text: appealText });
export type AppealInput = z.output<typeof appealBody>;

export const appealAnswerBody = z
  .strictObject({ decision: z.enum(['accepted', 'rejected']), text: z.string().trim().max(POLICY.EXAM_APPEAL_MAX_CHARS).default('') })
  .refine((b) => b.decision === 'accepted' || b.text !== '', { path: ['text'], error: 'exam.validation.appealReason' });
export type AppealAnswerInput = z.output<typeof appealAnswerBody>;

export const appealSettingsBody = z.strictObject({ enabled: z.boolean() });
