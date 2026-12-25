-- What people changed through an AI tool (docs/11-mcp-server.md §8): the fields before and after, and the request that takes it back.
-- Kept AI_CHANGE_RETENTION. course_id is NULL for something of the person's own, which only they see; otherwise the course's staff do.
CREATE TABLE ai_changes (
  id TEXT PRIMARY KEY,
  actor_id TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  course_id TEXT REFERENCES courses (id) ON DELETE CASCADE,
  target TEXT NOT NULL,
  target_id TEXT,
  -- What target_id is a row of: the attendance sheet or the assignment, when target_id is a student's.
  parent_id TEXT,
  action TEXT NOT NULL CHECK (action IN ('create', 'edit', 'delete')),
  title TEXT NOT NULL DEFAULT '',
  before_json JSONB,
  after_json JSONB,
  -- {method, path, body}; NULL when it cannot be taken back.
  undo_json JSONB,
  -- How to read the thing as it is now, to refuse taking back what somebody has changed since.
  check_json JSONB,
  undone_at TIMESTAMPTZ,
  undone_by TEXT,
  created_at TIMESTAMPTZ NOT NULL
);
CREATE INDEX ix_ai_changes_course ON ai_changes (course_id, created_at DESC) WHERE course_id IS NOT NULL;
CREATE INDEX ix_ai_changes_actor ON ai_changes (actor_id, created_at DESC);
CREATE INDEX ix_ai_changes_created ON ai_changes (created_at);
-- Who closed the notice of a page, and up to which change. course_id is '' for the person's own pages.
CREATE TABLE ai_change_dismissals (
  user_id TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  course_id TEXT NOT NULL DEFAULT '',
  target TEXT NOT NULL,
  dismissed_until TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (user_id, course_id, target)
);
