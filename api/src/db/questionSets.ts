/** Drizzle table of migration 0014_question_sets.sql (SDD §22.72), kept out of schema.ts like the other independent modules. */
import { index, integer, jsonb, pgTable, text, timestamp } from 'drizzle-orm/pg-core';
import type { ProgressMap, SetItem } from '../schemas/questionSets';
import { users } from './schema';

export const questionSets = pgTable(
  'question_sets',
  {
    id: text('id').primaryKey(),
    ownerId: text('owner_id')
      .notNull()
      .references(() => users.id, { onDelete: 'cascade' }),
    title: text('title').notNull(),
    itemsJson: jsonb('items_json').$type<SetItem[]>().notNull(),
    itemCount: integer('item_count').notNull(),
    bytes: integer('bytes').notNull(),
    rev: integer('rev').notNull().default(0),
    progressJson: jsonb('progress_json').$type<ProgressMap>(),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' }).notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' }).notNull(),
  },
  (t) => [index('ix_question_sets_owner').on(t.ownerId, t.updatedAt.desc())],
);
