/** Drizzle tables of migrations 0001_init.sql and 0035_review_item_index.sql (SDD §22.52), kept out of schema.ts like the other independent modules. */
import { index, pgTable, primaryKey, text } from 'drizzle-orm/pg-core';
import { integer } from './columns';

export const reviewStates = pgTable(
  'review_states',
  {
    userId: text('user_id').notNull(),
    itemId: text('item_id').notNull(),
    runNo: integer('run_no').notNull(),
    step: integer('step').notNull(),
    dueAt: integer('due_at'),
    reviewedAt: integer('reviewed_at').notNull(),
  },
  (t) => [primaryKey({ columns: [t.userId, t.itemId] }), index('ix_review_states_item').on(t.itemId)],
);

export const studyReminders = pgTable(
  'study_reminders',
  {
    userId: text('user_id').primaryKey(),
    hour: integer('hour').notNull(),
    lastSentDay: text('last_sent_day'),
    updatedAt: integer('updated_at').notNull(),
  },
  (t) => [index('ix_study_reminders_hour').on(t.hour)],
);

export const studyExams = pgTable(
  'study_exams',
  {
    id: text('id').primaryKey(),
    userId: text('user_id').notNull(),
    title: text('title').notNull(),
    examAt: integer('exam_at').notNull(),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [index('ix_study_exams_user').on(t.userId, t.examAt)],
);
