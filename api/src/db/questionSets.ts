/** Drizzle table of migrations 0014_question_sets.sql, 0018_question_set_sharing.sql, 0024_question_set_pictures.sql and 0033_question_set_history.sql (SDD §22.72, §22.82, §22.95, §22.99), kept out of schema.ts like the other independent modules. */
import { sql } from 'drizzle-orm';
import { index, integer, jsonb, pgTable, text, timestamp, uniqueIndex } from 'drizzle-orm/pg-core';
import type { PracticeRound, ProgressMap, SetItem } from '../schemas/questionSets';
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
    /** The secret of the share link; null = not shared. Never logged and only ever answered to the owner. */
    shareToken: text('share_token'),
    /** When sharing was last turned on; stays after turning it off. */
    sharedAt: timestamp('shared_at', { withTimezone: true, mode: 'date' }),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' }).notNull(),
    updatedAt: timestamp('updated_at', { withTimezone: true, mode: 'date' }).notNull(),
    /** When somebody last looked at it or worked with it (SDD §22.97), to the day; listing the sets does not count. */
    lastViewedAt: timestamp('last_viewed_at', { withTimezone: true, mode: 'date' }).notNull().defaultNow(),
    /** When the owner was told that it will be cleared; null = no notice pending. Any view clears it. */
    clearNotifiedAt: timestamp('clear_notified_at', { withTimezone: true, mode: 'date' }),
    /** The newest practice rounds, newest first (SDD §22.99); null = none recorded. */
    historyJson: jsonb('history_json').$type<PracticeRound[]>(),
  },
  (t) => [
    index('ix_question_sets_owner').on(t.ownerId, t.updatedAt.desc()),
    uniqueIndex('ux_question_sets_share')
      .on(t.shareToken)
      .where(sql`${t.shareToken} IS NOT NULL`),
    index('ix_qs_clear_notified')
      .on(t.clearNotifiedAt)
      .where(sql`${t.clearNotifiedAt} IS NOT NULL`),
    index('ix_qs_last_viewed')
      .on(t.lastViewedAt)
      .where(sql`${t.clearNotifiedAt} IS NULL`),
  ],
);
