-- Personal question sets (SDD §22.72): questions a person keeps outside any course, to practise or to add to a course later.
-- One row per set with every question in items_json, so reading a set is one statement and a set costs one index entry.
-- `bytes` is the UTF-8 size of the JSON as the Worker wrote it (the per-set cap); progress_json maps item id to the person's
-- own last result and is written once per practice session. Expand only: a new table nothing else reads.
CREATE TABLE question_sets (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  items_json JSONB NOT NULL,
  item_count INTEGER NOT NULL,
  bytes INTEGER NOT NULL,
  rev INTEGER NOT NULL DEFAULT 0,
  progress_json JSONB,
  created_at TIMESTAMPTZ NOT NULL,
  updated_at TIMESTAMPTZ NOT NULL
);
CREATE INDEX ix_question_sets_owner ON question_sets (owner_id, updated_at DESC);
