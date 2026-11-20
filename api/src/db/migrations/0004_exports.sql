-- UniCou migration 0004 — export jobs (SDD §8.3 匯出, §15).
CREATE TABLE export_jobs (
  id           TEXT PRIMARY KEY NOT NULL,
  course_id    TEXT NOT NULL REFERENCES courses (id),
  requested_by TEXT NOT NULL REFERENCES users (id),
  kind         TEXT NOT NULL CHECK (kind IN ('grade_summary', 'attendance', 'activity_result', 'exam_scores', 'peer_result', 'roster_groups', 'homework_zip')),
  format       TEXT NOT NULL CHECK (format IN ('csv', 'xlsx', 'zip')),
  params_json  TEXT NOT NULL DEFAULT '{}',
  status       TEXT NOT NULL DEFAULT 'queued' CHECK (status IN ('queued', 'running', 'done', 'failed', 'expired')),
  r2_key       TEXT,
  file_name    TEXT,
  row_count    INTEGER,
  error_code   TEXT,
  attempts     INTEGER NOT NULL DEFAULT 0,
  created_at   INTEGER NOT NULL,
  finished_at  INTEGER,
  expires_at   INTEGER,
  CHECK (status <> 'done' OR (r2_key IS NOT NULL AND expires_at IS NOT NULL))
);
CREATE INDEX ix_exp_course ON export_jobs (course_id, created_at DESC);
CREATE INDEX ix_exp_expiry ON export_jobs (expires_at) WHERE status = 'done';
