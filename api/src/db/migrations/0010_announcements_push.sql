-- UniCou migration 0010 — announcements, read marks and push device tokens
-- (SDD §8.3 公告 / device_tokens, §14.2; T-FBK-01, S-FBK-01, C-FBK-01).
CREATE TABLE announcements (
  id           TEXT PRIMARY KEY NOT NULL,
  course_id    TEXT NOT NULL REFERENCES courses (id),
  title        TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 100),
  body         TEXT NOT NULL DEFAULT '' CHECK (length(body) <= 10000),
  author_id    TEXT NOT NULL REFERENCES users (id),
  rev          INTEGER NOT NULL DEFAULT 0,
  published_at INTEGER NOT NULL,
  updated_at   INTEGER NOT NULL,
  deleted_at   INTEGER
);
CREATE INDEX ix_ann_course ON announcements (course_id, published_at DESC) WHERE deleted_at IS NULL;

-- S-FBK-01 unread marks: one row per (announcement, reader); absence = unread.
CREATE TABLE announcement_reads (
  announcement_id TEXT NOT NULL REFERENCES announcements (id),
  user_id         TEXT NOT NULL REFERENCES users (id),
  read_at         INTEGER NOT NULL,
  PRIMARY KEY (announcement_id, user_id)
);
CREATE INDEX ix_ann_reads_user ON announcement_reads (user_id);

CREATE TABLE device_tokens (
  token       TEXT PRIMARY KEY NOT NULL CHECK (length(token) BETWEEN 20 AND 4096),
  user_id     TEXT NOT NULL REFERENCES users (id),
  platform    TEXT NOT NULL CHECK (platform IN ('ios', 'android')),
  app_version TEXT CHECK (app_version IS NULL OR length(app_version) <= 40),
  created_at  INTEGER NOT NULL,
  updated_at  INTEGER NOT NULL
);
CREATE INDEX ix_dt_user ON device_tokens (user_id);
