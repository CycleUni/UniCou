/** Drizzle tables of migration 0131_study_review.sql (SDD §22.52), kept out of schema.ts like the other independent modules. */
import { index, integer, primaryKey, sqliteTable, text } from 'drizzle-orm/sqlite-core';

export const reviewStates = sqliteTable(
  'review_states',
  {
    userId: text('user_id').notNull(),
    itemId: text('item_id').notNull(),
    runNo: integer('run_no').notNull(),
    step: integer('step').notNull(),
    dueAt: integer('due_at'),
    reviewedAt: integer('reviewed_at').notNull(),
  },
  (t) => [primaryKey({ columns: [t.userId, t.itemId] })],
);

export const studyReminders = sqliteTable(
  'study_reminders',
  {
    userId: text('user_id').primaryKey(),
    hour: integer('hour').notNull(),
    lastSentDay: text('last_sent_day'),
    updatedAt: integer('updated_at').notNull(),
  },
  (t) => [index('ix_study_reminders_hour').on(t.hour)],
);
