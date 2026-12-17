/** Drizzle tables of the slides module (migration 0130_slides.sql), kept out of schema.ts like the other independent modules. */
import { pgTable, primaryKey, text } from 'drizzle-orm/pg-core';
import { integer } from './columns';

export const slideDecks = pgTable('slide_decks', {
  id: text('id').primaryKey(),
  courseId: text('course_id').notNull(),
  title: text('title').notNull(),
  pageCount: integer('page_count').notNull(),
  bytes: integer('bytes').notNull(),
  rightsConfirmedAt: integer('rights_confirmed_at').notNull(),
  createdAt: integer('created_at').notNull(),
  readyAt: integer('ready_at'),
});

export const slidePages = pgTable(
  'slide_pages',
  {
    deckId: text('deck_id').notNull(),
    pageNo: integer('page_no').notNull(),
    contentType: text('content_type', { enum: ['image/webp', 'image/jpeg'] }).notNull(),
    sizeBytes: integer('size_bytes').notNull(),
    uploaded: integer('uploaded', { mode: 'boolean' }).notNull().default(false),
  },
  (t) => [primaryKey({ columns: [t.deckId, t.pageNo] })],
);

export const slideQuestions = pgTable('slide_questions', {
  activityId: text('activity_id').primaryKey(),
  deckId: text('deck_id').notNull(),
  pageNo: integer('page_no').notNull(),
  createdAt: integer('created_at').notNull(),
});
