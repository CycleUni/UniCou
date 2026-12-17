/** Drizzle tables of migration 0137_score_corrections.sql (SDD §22.58), kept out of schema.ts like the other independent modules. */
import { index, pgTable, primaryKey, text, uniqueIndex } from 'drizzle-orm/pg-core';
import { integer, real } from './columns';

export const scoreCorrections = pgTable(
  'score_corrections',
  {
    id: text('id').primaryKey(),
    courseId: text('course_id').notNull(),
    activityId: text('activity_id').notNull(),
    itemId: text('item_id').notNull(),
    runNo: integer('run_no').notNull(),
    op: text('op', { enum: ['set_key', 'add_accepted', 'full_credit'] }).notNull(),
    keyBeforeJson: text('key_before_json').notNull(),
    keyAfterJson: text('key_after_json').notNull(),
    reason: text('reason').notNull(),
    rosterFrozen: integer('roster_frozen', { mode: 'boolean' }).notNull().default(false),
    actorId: text('actor_id').notNull(),
    idemKey: text('idem_key').notNull(),
    requestHash: text('request_hash').notNull(),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [
    uniqueIndex('ux_score_corrections_idem').on(t.activityId, t.idemKey),
    index('ix_score_corrections_activity').on(t.activityId, t.createdAt),
  ],
);

export const scoreCorrectionChanges = pgTable(
  'score_correction_changes',
  {
    correctionId: text('correction_id')
      .notNull()
      .references(() => scoreCorrections.id, { onDelete: 'cascade' }),
    submissionId: text('submission_id').notNull(),
    userId: text('user_id').notNull(),
    responseId: text('response_id'),
    itemBefore: real('item_before'),
    itemAfter: real('item_after'),
    totalBefore: real('total_before'),
    totalAfter: real('total_after'),
    replacedManual: real('replaced_manual'),
    replacedGradedBy: text('replaced_graded_by'),
  },
  (t) => [primaryKey({ columns: [t.correctionId, t.submissionId] }), index('ix_score_correction_changes_user').on(t.userId)],
);
