/** Drizzle table of migration 0133_activity_explain.sql (SDD §22.54.3). */
import { pgTable, text } from 'drizzle-orm/pg-core';
import { integer } from './columns';

export const activityExplain = pgTable('activity_explain', {
  activityId: text('activity_id').primaryKey(),
  updatedAt: integer('updated_at').notNull(),
});
