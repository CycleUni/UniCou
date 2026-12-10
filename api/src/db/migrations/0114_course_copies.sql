-- Whole-course copy (SDD §22.34). One row per (actor, Idempotency-Key): the new course's id, the files copied so far
-- (a big course takes several requests) and, once the course exists, the result, so a resent request returns it and
-- never makes a second course. Kept IDEMPOTENCY_TTL, then purged by the hourly cleanup. No foreign keys: the new course
-- does not exist until the last step. Additive only: safe to apply before the new Worker is deployed.
CREATE TABLE course_copies (
  actor_id         TEXT NOT NULL,
  idem_key         TEXT NOT NULL,
  source_course_id TEXT NOT NULL,
  body_hash        TEXT NOT NULL,
  new_course_id    TEXT NOT NULL,
  files_json       TEXT NOT NULL DEFAULT '{}',
  result_json      TEXT,
  created_at       INTEGER NOT NULL,
  PRIMARY KEY (actor_id, idem_key)
);
CREATE INDEX ix_course_copies_created ON course_copies (created_at);
