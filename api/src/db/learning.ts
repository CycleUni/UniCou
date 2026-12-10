/** Drizzle table of migration 0128_activity_learning.sql (SDD §22.49), kept out of schema.ts like the other independent modules. */
import { integer, sqliteTable, text } from 'drizzle-orm/sqlite-core';

export const activityLearning = sqliteTable('activity_learning', {
  activityId: text('activity_id').primaryKey(),
  confidence: integer('confidence', { mode: 'boolean' }).notNull().default(false),
  transferActivityId: text('transfer_activity_id'),
  updatedAt: integer('updated_at').notNull(),
});
