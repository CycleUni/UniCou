/** Drizzle tables of the SEB module (migration 0110_seb.sql), kept out of schema.ts like the other independent modules. */
import { drizzle } from 'drizzle-orm/d1';
import { index, integer, primaryKey, sqliteTable, text } from 'drizzle-orm/sqlite-core';

export const sebSettings = sqliteTable('seb_settings', {
  activityId: text('activity_id').primaryKey(),
  mode: text('mode', { enum: ['off', 'record', 'required'] }).notNull(),
  verify: text('verify', { enum: ['config_key', 'browser_exam_key', 'either', 'both'] }).notNull(),
  bekJson: text('bek_json').notNull().default('[]'),
  templateXml: text('template_xml'),
  optionsJson: text('options_json').notNull().default('{}'),
  quitHash: text('quit_hash'),
  tatMode: text('tat_mode', { enum: ['off', 'record', 'required'] })
    .notNull()
    .default('off'),
  tatOptionsJson: text('tat_options_json').notNull().default('{}'),
  browserJson: text('browser_json').notNull().default('{}'),
  updatedBy: text('updated_by').notNull(),
  updatedAt: integer('updated_at').notNull(),
});

export const sebExemptions = sqliteTable(
  'seb_exemptions',
  {
    activityId: text('activity_id').notNull(),
    userId: text('user_id').notNull(),
    setBy: text('set_by').notNull(),
    setAt: integer('set_at').notNull(),
  },
  (t) => [primaryKey({ columns: [t.activityId, t.userId] })],
);

export const sebEvents = sqliteTable(
  'seb_events',
  {
    id: text('id').primaryKey(),
    activityId: text('activity_id').notNull(),
    userId: text('user_id').notNull(),
    reason: text('reason').notNull(),
    enforced: integer('enforced', { mode: 'boolean' }).notNull(),
    userAgent: text('user_agent'),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [index('ix_seb_events_activity').on(t.activityId, t.createdAt)],
);

export const sebLogins = sqliteTable(
  'seb_logins',
  {
    id: text('id').primaryKey(),
    activityId: text('activity_id').notNull(),
    userId: text('user_id').notNull(),
    settingsAt: integer('settings_at').notNull(),
    configKey: text('config_key'),
    createdAt: integer('created_at').notNull(),
    usedAt: integer('used_at'),
    /** Migration 0144: a short code typed in the exam browser, stored only as its keyed hash. */
    shortHash: text('short_hash'),
  },
  (t) => [index('ix_seb_logins_user').on(t.activityId, t.userId, t.createdAt), index('ix_seb_logins_short').on(t.activityId, t.shortHash)],
);

export function sebDb(d1: D1Database) {
  return drizzle(d1, { schema: { sebSettings, sebExemptions, sebEvents, sebLogins } });
}
export type SebDb = ReturnType<typeof sebDb>;
