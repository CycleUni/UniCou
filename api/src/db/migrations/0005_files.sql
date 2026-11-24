-- UniCou migration 0005 — two-step uploads (SDD §8.3 檔案, §13).
CREATE TABLE files (
  id            TEXT PRIMARY KEY NOT NULL,
  owner_id      TEXT NOT NULL REFERENCES users (id),
  course_id     TEXT REFERENCES courses (id),
  purpose       TEXT NOT NULL CHECK (purpose IN ('item_media', 'option_media', 'answer_image', 'announcement', 'assignment_submission', 'assignment_brief', 'explanation')),
  r2_key        TEXT NOT NULL UNIQUE,
  content_type  TEXT NOT NULL,
  size_bytes    INTEGER NOT NULL CHECK (size_bytes >= 0),
  original_name TEXT CHECK (original_name IS NULL OR length(original_name) <= 200),
  status        TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'committed', 'orphaned')),
  created_at    INTEGER NOT NULL,
  committed_at  INTEGER,
  CHECK ((status = 'pending') = (committed_at IS NULL) OR status = 'orphaned')
);
CREATE INDEX ix_files_pending ON files (status, created_at) WHERE status = 'pending';
CREATE INDEX ix_files_orphaned ON files (status) WHERE status = 'orphaned';
CREATE INDEX ix_files_owner ON files (owner_id, created_at);

CREATE TABLE attachments (
  owner_type TEXT NOT NULL CHECK (owner_type IN ('announcement', 'assignment')),
  owner_id   TEXT NOT NULL,
  file_id    TEXT NOT NULL REFERENCES files (id),
  sort       INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (owner_type, owner_id, file_id)
);
