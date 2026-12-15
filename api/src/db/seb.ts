/** Drizzle tables of the SEB module (migrations 0110_seb.sql, 0111_seb_logins.sql, 0143_seb_hardening.sql), kept out of schema.ts like the other independent modules. */
import { sql } from 'drizzle-orm';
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
  /** A recent nonce under the hash on each protected request, and the classroom network allowlist (CIDR JSON array). */
  strictNonce: integer('strict_nonce', { mode: 'boolean' }).notNull().default(false),
  ipAllowJson: text('ip_allow_json').notNull().default('[]'),
  /** sealSecret of the proctor password; null = files are not encrypted. */
  proctorPasswordSealed: text('proctor_password_sealed'),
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
    configKey: text('config_key'),
    createdAt: integer('created_at').notNull(),
    usedAt: integer('used_at'),
    /** A short code typed in the exam browser, stored only as its keyed hash; null = a code a launch carries. */
    shortHash: text('short_hash'),
    /** The class-wide Config Key of the settings the file was made from (login.ts launchKeys); set with configKey. */
    settingsKey: text('settings_key'),
    /** When the file carrying the code was fetched; the code's TTL counts from here (from createdAt for a code no file carries). */
    fetchedAt: integer('fetched_at'),
  },
  (t) => [
    index('ix_seb_logins_user').on(t.activityId, t.userId, t.createdAt),
    index('ix_seb_logins_short')
      .on(t.activityId, t.shortHash)
      .where(sql`short_hash IS NOT NULL`),
  ],
);

export function sebDb(d1: D1Database) {
  return drizzle(d1, { schema: { sebSettings, sebExemptions, sebEvents, sebLogins } });
}
export type SebDb = ReturnType<typeof sebDb>;
