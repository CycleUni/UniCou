-- Notification center inbox: one row per recipient per event, written by services/notify/inbox.ts
-- (notify / notifyMany). Title/body/link are snapshots taken at event time, so the inbox still reads
-- correctly after the source row is edited or deleted. Timestamps are epoch ms (BIGINT), like the rest of
-- the schema. Expand only: new tables nothing else reads.
-- `dedupe_key` is unique per user where present: a fan-out shares one key across recipients, and a
-- producer that runs twice (cron retry, queue redelivery) inserts nothing the second time.
CREATE TABLE notifications (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  kind TEXT NOT NULL,
  course_id TEXT,
  ref_id TEXT,
  title TEXT NOT NULL,
  body TEXT,
  link TEXT NOT NULL DEFAULT '/notifications',
  dedupe_key TEXT,
  created_at BIGINT NOT NULL,
  read_at BIGINT
);
CREATE UNIQUE INDEX ux_notifications_dedupe ON notifications (user_id, dedupe_key) WHERE dedupe_key IS NOT NULL;
CREATE INDEX ix_notifications_user_created ON notifications (user_id, created_at DESC, id DESC);
CREATE INDEX ix_notifications_user_unread ON notifications (user_id, created_at DESC, id DESC) WHERE read_at IS NULL;
CREATE INDEX ix_notifications_created ON notifications (created_at);

-- The notification center's own push switch (default on: no row = on). A separate table, not a users
-- column: roster import inserts users rows by column position. The per-kind switches stay in
-- users.notify_prefs_json; this one gates every inbox push.
CREATE TABLE user_notification_prefs (
  user_id TEXT PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
  push_enabled BIGINT NOT NULL DEFAULT 1,
  updated_at BIGINT NOT NULL
);
