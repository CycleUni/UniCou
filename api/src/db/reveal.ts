/** Drizzle tables of migrations 0001_init.sql and 0031_reveal_original_files.sql (SDD §22.61), kept out of schema.ts like the other independent modules. */
import { index, pgTable, primaryKey, text } from 'drizzle-orm/pg-core';
import { integer } from './columns';

export const assignmentReveals = pgTable('assignment_reveals', {
  assignmentId: text('assignment_id').primaryKey(),
  untilAt: integer('until_at').notNull(),
  allowRevision: integer('allow_revision', { mode: 'boolean' }).notNull().default(false),
  remindedAt: integer('reminded_at'),
  enabledBy: text('enabled_by').notNull(),
  createdAt: integer('created_at').notNull(),
});

export const assignmentRevealReplies = pgTable(
  'assignment_reveal_replies',
  {
    assignmentId: text('assignment_id').notNull(),
    userId: text('user_id').notNull(),
    openedAt: integer('opened_at').notNull(),
    respondedAt: integer('responded_at'),
    point: text('point'),
    note: text('note').notNull().default(''),
    originalFileId: text('original_file_id'),
    revisionFileId: text('revision_file_id'),
    result: text('result', { enum: ['accepted', 'rejected'] }),
    resolvedBy: text('resolved_by'),
    resolvedAt: integer('resolved_at'),
    /** Every file of the original submission, a JSON array of ids; NULL = `original_file_id` alone. */
    originalFileIdsJson: text('original_file_ids_json'),
  },
  (t) => [primaryKey({ columns: [t.assignmentId, t.userId] }), index('ix_assignment_reveal_replies_user').on(t.userId)],
);
