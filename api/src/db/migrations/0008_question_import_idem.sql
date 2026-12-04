-- Question import Idempotency-Key (T-QST-14; SDD §22.27). One row per (actor, key): the hash of the request
-- (course, status and the file bytes) and the result returned, so a resent import returns the same result and never
-- creates the questions twice; the same key with another file or status is 422 common.errIdempotencyMismatch.
-- Kept IDEMPOTENCY_TTL (24 h), then purged by the hourly cleanup. Written in the same D1 batch as the questions, so
-- a row exists exactly when the import was committed. No foreign keys: rows are short-lived and only read by key.
CREATE TABLE question_import_keys (
  actor_id    TEXT NOT NULL,
  idem_key    TEXT NOT NULL,
  course_id   TEXT NOT NULL,
  body_hash   TEXT NOT NULL,
  result_json TEXT NOT NULL,
  created_at  INTEGER NOT NULL,
  PRIMARY KEY (actor_id, idem_key)
);
CREATE INDEX ix_question_import_keys_created ON question_import_keys (created_at);
