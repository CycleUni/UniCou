-- Weighted course grade (T-GRD-08, D-08 revised; SDD §22.19). One scheme per course: component weights and the
-- attendance credit rules as JSON (validated by the API), and whether students may read their own grade.
-- Nothing is stored per student: grades are computed from D1 on every read, like the other statistics (D-16).
CREATE TABLE grade_schemes (
  course_id           TEXT PRIMARY KEY NOT NULL REFERENCES courses (id),
  config_json         TEXT NOT NULL,
  visible_to_students INTEGER NOT NULL DEFAULT 0 CHECK (visible_to_students IN (0, 1)),
  rev                 INTEGER NOT NULL DEFAULT 0,
  updated_by          TEXT,
  updated_at          INTEGER NOT NULL
);

-- export_jobs.kind gains 'weighted_grades'. SQLite cannot alter a CHECK constraint: rebuild the table
-- (nothing references export_jobs).
CREATE TABLE export_jobs_new (
  id           TEXT PRIMARY KEY NOT NULL,
  course_id    TEXT NOT NULL REFERENCES courses (id),
  requested_by TEXT NOT NULL REFERENCES users (id),
  kind         TEXT NOT NULL CHECK (kind IN ('grade_summary', 'attendance', 'activity_result', 'exam_scores', 'weighted_grades', 'peer_result', 'roster_groups', 'homework_zip')),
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
INSERT INTO export_jobs_new SELECT id, course_id, requested_by, kind, format, params_json, status, r2_key, file_name, row_count,
  error_code, attempts, created_at, finished_at, expires_at FROM export_jobs;
DROP TABLE export_jobs;
ALTER TABLE export_jobs_new RENAME TO export_jobs;
CREATE INDEX ix_exp_course ON export_jobs (course_id, created_at DESC);
CREATE INDEX ix_exp_expiry ON export_jobs (expires_at) WHERE status = 'done';
