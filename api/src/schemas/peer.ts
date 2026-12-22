/**
 * Peer review inputs (SDD §8.3 peer review, §9.2; T-PEER-01～04, S-PEER-01～02, D-01).
 * Messages are i18n keys (SDD §7 #16).
 */
import { z } from 'zod';
import { uuid } from './common';

/** D-01: each criterion scores 1..max_score, max_score 1..30 (default 10). */
export const PEER_SCORE_MAX = 30;
export const PEER_SCORE_DEFAULT = 10;
export const PEER_CRITERIA_MAX = 20;
export const PEER_COMMENT_MAX = 1000;
export const PEER_TARGETS_MAX = 100;

const scoreRange = 'peer.validation.maxScoreRange';

export const criterionInput = z
  .object({
    name: z.string().trim().min(1, 'peer.validation.criterionNameRequired').max(50, 'peer.validation.criterionNameTooLong'),
    max_score: z.number(scoreRange).int(scoreRange).min(1, scoreRange).max(PEER_SCORE_MAX, scoreRange).default(PEER_SCORE_DEFAULT),
    /** Optional description per score (T-PEER-02): index 0 describes score 1; at most max_score entries. */
    descriptions: z
      .array(z.string().trim().max(200, 'peer.validation.descriptionTooLong'))
      .max(PEER_SCORE_MAX, 'peer.validation.descriptionsTooMany')
      .nullable()
      .optional(),
    rating_enabled: z.boolean('peer.validation.ratingEnabled').default(true),
    comment_enabled: z.boolean('peer.validation.commentEnabled').default(true),
  })
  .superRefine((c, ctx) => {
    if (!c.rating_enabled && !c.comment_enabled)
      ctx.addIssue({ code: 'custom', path: ['rating_enabled'], message: 'peer.validation.criterionEmpty' });
    if (c.descriptions && c.descriptions.length > c.max_score)
      ctx.addIssue({ code: 'custom', path: ['descriptions'], message: 'peer.validation.descriptionsTooMany' });
  });
export type CriterionInput = z.output<typeof criterionInput>;

/** T-PEER-01/02: `inter` = groups rate the presenting group(s); `intra` = members rate their teammates. */
export const peerSettingsInput = z.object({
  mode: z.enum(['inter', 'intra'], 'peer.validation.mode').default('inter'),
  criteria: z.array(criterionInput).min(1, 'peer.validation.criteriaRequired').max(PEER_CRITERIA_MAX, 'peer.validation.tooManyCriteria'),
});
export type PeerSettingsInput = z.output<typeof peerSettingsInput>;

/** PUT /activities/{aid}/peer/targets — the whole set of reviewable groups (naturally idempotent). */
export const peerTargetsBody = z
  .object({
    group_ids: z.array(uuid, 'peer.validation.groupIds').max(PEER_TARGETS_MAX, 'peer.validation.tooManyTargets'),
  })
  .superRefine((b, ctx) => {
    if (new Set(b.group_ids).size !== b.group_ids.length)
      ctx.addIssue({ code: 'custom', path: ['group_ids'], message: 'peer.validation.duplicateGroup' });
  });
export type PeerTargetsBody = z.output<typeof peerTargetsBody>;

const scoreValue = 'peer.validation.scoreRange';

/** POST /activities/{aid}/peer-reviews — one target, one entry per criterion (S-PEER-01/02). */
export const peerReviewBody = z
  .object({
    target_group_id: uuid.optional(),
    target_user_id: uuid.optional(),
    scores: z
      .array(
        z
          .object({
            criterion_id: uuid,
            score: z.number(scoreValue).int(scoreValue).min(1, scoreValue).max(PEER_SCORE_MAX, scoreValue).nullable().optional(),
            comment: z
              .string('peer.validation.commentTooLong')
              .trim()
              .max(PEER_COMMENT_MAX, 'peer.validation.commentTooLong')
              .nullable()
              .optional(),
          })
          .strict(),
        'peer.validation.scoresRequired',
      )
      .min(1, 'peer.validation.scoresRequired')
      .max(PEER_CRITERIA_MAX, 'peer.validation.tooManyCriteria'),
  })
  .strict()
  .superRefine((b, ctx) => {
    if ((b.target_group_id === undefined) === (b.target_user_id === undefined))
      ctx.addIssue({ code: 'custom', path: ['target_group_id'], message: 'peer.validation.oneTarget' });
    if (new Set(b.scores.map((s) => s.criterion_id)).size !== b.scores.length)
      ctx.addIssue({ code: 'custom', path: ['scores'], message: 'peer.validation.duplicateCriterion' });
  });
export type PeerReviewBody = z.output<typeof peerReviewBody>;

/** GET /activities/{aid}/peer/results — `hide_reviewers` drops who wrote each comment (T-PEER-04). */
export const peerResultsQuery = z.object({
  hide_reviewers: z
    .enum(['true', 'false', '1', '0'], 'peer.validation.hideReviewers')
    .optional()
    .transform((v) => v === 'true' || v === '1'),
});
