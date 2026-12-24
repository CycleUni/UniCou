-- Versions of hand-added classes that were edited or deleted (SDD §22.10), kept TIMETABLE_HISTORY_RETENTION so that a slip, by hand
-- or by an AI tool, can be undone. A table of its own and not a deleted_at on the entries: nothing that reads the timetable has to
-- know, the previous release included. entry_id is the class it was, which may still exist (edited) or not (deleted).
CREATE TABLE personal_timetable_history (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  entry_id TEXT NOT NULL,
  action TEXT NOT NULL CHECK (action IN ('edit', 'delete')),
  title TEXT NOT NULL,
  weekday INTEGER NOT NULL,
  period_from INTEGER NOT NULL,
  period_to INTEGER NOT NULL,
  location TEXT,
  teacher TEXT,
  sort INTEGER NOT NULL DEFAULT 0,
  created_at BIGINT NOT NULL,
  removed_at TIMESTAMPTZ NOT NULL
);
CREATE INDEX ix_pth_user ON personal_timetable_history (user_id, removed_at DESC, id);
CREATE INDEX ix_pth_removed ON personal_timetable_history (removed_at);
