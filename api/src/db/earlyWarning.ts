/** Drizzle table of migration 0139_early_warning.sql (SDD §22.60), kept out of schema.ts like the other independent modules. */
import { pgTable, text, uniqueIndex } from 'drizzle-orm/pg-core';
import { integer } from './columns';

export const earlyWarningReviews = pgTable(
  'early_warning_reviews',
  {
    id: text('id').primaryKey(),
    courseId: text('course_id').notNull(),
    userId: text('user_id').notNull(),
    decision: text('decision', { enum: ['confirmed', 'excluded'] }).notNull(),
    reasonsJson: text('reasons_json').notNull(),
    note: text('note'),
    decidedBy: text('decided_by').notNull(),
    decidedAt: integer('decided_at').notNull(),
  },
  (t) => [uniqueIndex('ux_early_warning_reviews_student').on(t.courseId, t.userId)],
);
