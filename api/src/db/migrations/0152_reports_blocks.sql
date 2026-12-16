-- Reporting and blocking (SDD §22.63; App Store Guideline 1.2). Additive only.
-- A block: the blocked person can no longer send the blocker friend requests or see their profile, any friendship
-- between them ends, and the blocker stops seeing their discussion replies (course staff still see everything).
CREATE TABLE user_blocks (
  blocker_id TEXT NOT NULL,
  blocked_id TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (blocker_id, blocked_id)
);
CREATE INDEX ix_user_blocks_blocked ON user_blocks (blocked_id);

-- A report of a discussion reply, a class Q&A question or a person. Course content goes to that course's staff,
-- everything to platform admins. One report per reporter and target; resolved ones are deleted after 180 days.
CREATE TABLE content_reports (
  id          TEXT PRIMARY KEY NOT NULL,
  reporter_id TEXT NOT NULL,
  kind        TEXT NOT NULL CHECK (kind IN ('reply', 'question', 'user')),
  target_id   TEXT NOT NULL,
  course_id   TEXT,
  reason      TEXT NOT NULL CHECK (reason IN ('spam', 'harassment', 'inappropriate', 'other')),
  note        TEXT CHECK (note IS NULL OR length(note) <= 500),
  status      TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved')),
  resolved_by TEXT,
  resolved_at INTEGER,
  created_at  INTEGER NOT NULL
);
CREATE UNIQUE INDEX ux_content_reports_once ON content_reports (reporter_id, kind, target_id);
CREATE INDEX ix_content_reports_course ON content_reports (course_id, status, created_at);
CREATE INDEX ix_content_reports_status ON content_reports (status, created_at);
