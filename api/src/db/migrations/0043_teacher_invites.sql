SET LOCAL lock_timeout = '5s';
-- Teacher invitation links (SDD §22.114): a school's link that fills in the teacher application and marks it invited. It grants no
-- role. Only the token's SHA-256 is kept. Times are milliseconds, like `teacher_applications`.
-- Expand only: a new table and a new nullable column, which the previous release neither reads nor writes.
CREATE TABLE teacher_invites (
  id         TEXT PRIMARY KEY,
  school_id  TEXT NOT NULL REFERENCES schools (id) ON DELETE CASCADE,
  token_hash TEXT NOT NULL,
  created_by TEXT REFERENCES users (id) ON DELETE SET NULL,
  created_at BIGINT NOT NULL,
  expires_at BIGINT NOT NULL,
  ended_at   BIGINT
);
CREATE UNIQUE INDEX ux_teacher_invites_token ON teacher_invites (token_hash);
CREATE INDEX ix_teacher_invites_school ON teacher_invites (school_id, created_at DESC);

ALTER TABLE teacher_applications ADD COLUMN invite_id TEXT REFERENCES teacher_invites (id) ON DELETE SET NULL;
CREATE INDEX ix_teacher_apps_invite ON teacher_applications (invite_id) WHERE invite_id IS NOT NULL;
