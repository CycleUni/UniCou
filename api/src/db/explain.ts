/** Drizzle table of migration 0133_activity_explain.sql (SDD §22.54.3). */
import { integer, sqliteTable, text } from 'drizzle-orm/sqlite-core';

export const activityExplain = sqliteTable('activity_explain', {
  activityId: text('activity_id').primaryKey(),
  updatedAt: integer('updated_at').notNull(),
});
