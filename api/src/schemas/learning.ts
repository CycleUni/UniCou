/** Bodies of /activities/{aid}/learning and /rounds (SDD §22.49). */
import * as z from 'zod';
import { POLICY } from '../lib/policy';
import { uuid } from './common';

export const learningSettingsBody = z
  .strictObject({
    confidence: z.boolean('learning.validation.confidenceFlag').optional(),
    transfer_activity_id: uuid.nullable().optional(),
  })
  .refine((b) => b.confidence !== undefined || b.transfer_activity_id !== undefined, { error: 'common.validation.nothingToUpdate' });
export type LearningSettingsInput = z.output<typeof learningSettingsBody>;

const seconds = 'learning.validation.discussionSec';
export const roundsBody = z.strictObject({
  /** `discuss` closes round 1 and starts the countdown; `revote` ends the countdown early. */
  action: z.enum(['discuss', 'revote'], 'learning.validation.action'),
  discussion_sec: z
    .number(seconds)
    .int(seconds)
    .min(POLICY.PEER_DISCUSSION_SEC_MIN, seconds)
    .max(POLICY.PEER_DISCUSSION_SEC_MAX, seconds)
    .default(POLICY.PEER_DISCUSSION_SEC_DEFAULT),
});
export type RoundsInput = z.output<typeof roundsBody>;

/** SDD §22.57.2: what the teacher did with the decision card. */
export const decisionActionBody = z.strictObject({
  action: z.enum(['discuss', 'verify', 'advance', 'ignore'], 'learning.validation.action'),
});
export type DecisionAction = z.output<typeof decisionActionBody>['action'];

export const OVERRIDE_REASONS = ['threshold', 'no_time', 'understood', 'explain_first', 'bad_question', 'other'] as const;
/** Optional, after choosing something else than the suggestion. */
export const decisionReasonBody = z.strictObject({ reason: z.enum(OVERRIDE_REASONS, 'learning.validation.overrideReason') });
