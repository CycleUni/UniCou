/** Drizzle tables of migrations 0001 and 0044 (SDD §22.58), kept out of schema.ts like the other independent modules. */
import { index, pgTable, primaryKey, text, uniqueIndex } from 'drizzle-orm/pg-core';
import { sql } from 'drizzle-orm';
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

export const scoreVersions = pgTable(
  'score_versions',
  {
    id: text('id').primaryKey(),
    courseId: text('course_id').notNull(),
    activityId: text('activity_id').notNull(),
    runNo: integer('run_no').notNull(),
    versionNo: integer('version_no').notNull(),
    reason: text('reason', { enum: ['published', 'corrected'] }).notNull(),
    correctionId: text('correction_id'),
    actorId: text('actor_id'),
    hash: text('hash').notNull(),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [uniqueIndex('ux_score_versions_no').on(t.activityId, t.runNo, t.versionNo), index('ix_score_versions_course').on(t.courseId)],
);

export const scoreVersionRows = pgTable(
  'score_version_rows',
  {
    versionId: text('version_id')
      .notNull()
      .references(() => scoreVersions.id, { onDelete: 'cascade' }),
    submissionId: text('submission_id').notNull(),
    userId: text('user_id').notNull(),
    total: real('total'),
    items: text('items').notNull(),
  },
  (t) => [
    primaryKey({ columns: [t.versionId, t.submissionId] }),
    index('ix_score_version_rows_submission').on(t.submissionId),
    index('ix_score_version_rows_user').on(t.userId),
  ],
);

export const APPEAL_CATEGORIES = ['key', 'grading', 'other'] as const;

export const scoreAppeals = pgTable(
  'score_appeals',
  {
    id: text('id').primaryKey(),
    courseId: text('course_id').notNull(),
    activityId: text('activity_id').notNull(),
    runNo: integer('run_no').notNull(),
    itemId: text('item_id').notNull(),
    submissionId: text('submission_id').notNull(),
    userId: text('user_id').notNull(),
    category: text('category', { enum: APPEAL_CATEGORIES }).notNull(),
    body: text('body').notNull(),
    status: text('status', { enum: ['open', 'accepted', 'rejected'] })
      .notNull()
      .default('open'),
    answerBody: text('answer_body'),
    answeredBy: text('answered_by'),
    scoreAtAnswer: real('score_at_answer'),
    createdAt: integer('created_at').notNull(),
    answeredAt: integer('answered_at'),
  },
  (t) => [
    uniqueIndex('ux_score_appeals_open')
      .on(t.activityId, t.runNo, t.itemId, t.userId)
      .where(sql`status = 'open'`),
    index('ix_score_appeals_activity').on(t.activityId, t.runNo, t.userId),
    index('ix_score_appeals_course').on(t.courseId, t.status),
    index('ix_score_appeals_user').on(t.userId),
  ],
);
