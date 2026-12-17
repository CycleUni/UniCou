/** Drizzle table of migration 0128_activity_learning.sql (SDD §22.49), kept out of schema.ts like the other independent modules. */
import { pgTable, primaryKey, text } from 'drizzle-orm/pg-core';
import { integer, real } from './columns';

export const activityLearning = pgTable('activity_learning', {
  activityId: text('activity_id').primaryKey(),
  confidence: integer('confidence', { mode: 'boolean' }).notNull().default(false),
  transferActivityId: text('transfer_activity_id'),
  updatedAt: integer('updated_at').notNull(),
});

/** Drizzle table of migration 0136_decision_cards.sql (SDD §22.57.2). */
export const decisionCards = pgTable(
  'decision_cards',
  {
    activityId: text('activity_id').notNull(),
    runNo: integer('run_no').notNull(),
    openedAt: integer('opened_at').notNull(),
    round: integer('round').notNull(),
    sessionId: text('session_id'),
    questionId: text('question_id').notNull(),
    closedAt: integer('closed_at').notNull(),
    thresholdsVersion: text('thresholds_version').notNull(),
    presetId: text('preset_id').notNull(),
    nEligible: integer('n_eligible').notNull(),
    nRoster: integer('n_roster').notNull(),
    nAnswered: integer('n_answered').notNull(),
    nCorrect: integer('n_correct').notNull(),
    correctRate: real('correct_rate'),
    correctRateRoster: real('correct_rate_roster'),
    maxDistractorOptionId: text('max_distractor_option_id'),
    maxDistractorRateAnswered: real('max_distractor_rate_answered'),
    maxDistractorRateRoster: real('max_distractor_rate_roster'),
    nonresponseRate: real('nonresponse_rate'),
    sureWrong: integer('sure_wrong'),
    confidence: text('confidence').notNull(),
    recommendationGlobal: text('recommendation_global').notNull(),
    recommendationShadowExplore: text('recommendation_shadow_explore').notNull(),
    recommendationShadowStrict: text('recommendation_shadow_strict').notNull(),
    recommendationEffective: text('recommendation_effective').notNull(),
    teacherAction: text('teacher_action'),
    teacherChosenAction: text('teacher_chosen_action'),
    overrideReason: text('override_reason'),
    actedAt: integer('acted_at'),
    verifyActivityId: text('verify_activity_id'),
    verifyRunNo: integer('verify_run_no'),
    repairAnswered: integer('repair_answered'),
    repairCorrectRate: real('repair_correct_rate'),
    repairClusterRate: real('repair_cluster_rate'),
    repairVerdict: text('repair_verdict'),
    verifiedAt: integer('verified_at'),
  },
  (t) => [primaryKey({ columns: [t.activityId, t.runNo, t.openedAt, t.round] })],
);
