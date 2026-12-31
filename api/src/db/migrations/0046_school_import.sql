SET LOCAL lock_timeout = '5s';
-- School import (docs/superpowers/specs/2026-12-31-school-import-design.md, SDD §22.116): rows are staged under a run, compared with the
-- live courses in SQL, and applied course by course. Times are milliseconds.
-- Expand only: new tables, which the previous release neither reads nor writes. school_roster_sources stays in use; its rows are
-- copied into import_sources by the migration of the release that reads them from there.

CREATE TABLE import_sources (
  id            TEXT PRIMARY KEY,
  school_id     TEXT NOT NULL REFERENCES schools (id) ON DELETE CASCADE,
  name          TEXT NOT NULL,
  kind          TEXT NOT NULL CHECK (kind IN ('file', 'api')),
  enabled       BIGINT NOT NULL DEFAULT 0 CHECK (enabled IN (0, 1)),
  config_json   TEXT NOT NULL,
  secret_sealed TEXT,
  term          TEXT,
  auto_apply    BIGINT NOT NULL DEFAULT 0 CHECK (auto_apply IN (0, 1)),
  hour          BIGINT CHECK (hour BETWEEN 0 AND 23),
  last_run_at   BIGINT,
  updated_by    TEXT,
  updated_at    BIGINT NOT NULL
);
CREATE INDEX ix_import_sources_school ON import_sources (school_id);

CREATE TABLE import_runs (
  id            TEXT PRIMARY KEY,
  school_id     TEXT NOT NULL REFERENCES schools (id) ON DELETE CASCADE,
  source_id     TEXT REFERENCES import_sources (id) ON DELETE SET NULL,
  term          TEXT NOT NULL,
  file_name     TEXT,
  status        TEXT NOT NULL CHECK (status IN ('collecting', 'checking', 'ready', 'held', 'applying', 'done', 'cancelled', 'failed')),
  expected_rows BIGINT NOT NULL,
  -- A platform admin checked it, so its rows may make anybody a teacher (SDD §22.20).
  any_teacher   BIGINT NOT NULL DEFAULT 0 CHECK (any_teacher IN (0, 1)),
  held_json     TEXT,
  counts_json   TEXT,
  -- The step that is working on the run, and until when nobody else may; after a failed step, when to try again.
  lease         TEXT,
  lease_until   BIGINT,
  attempts      BIGINT NOT NULL DEFAULT 0,
  error         TEXT,
  created_by    TEXT NOT NULL,
  created_at    BIGINT NOT NULL,
  applied_by    TEXT,
  applied_at    BIGINT,
  ended_at      BIGINT,
  updated_at    BIGINT NOT NULL,
  rows_purged   BIGINT NOT NULL DEFAULT 0 CHECK (rows_purged IN (0, 1))
);
CREATE INDEX ix_import_runs_school ON import_runs (school_id, created_at DESC);
-- One unfinished run per school.
CREATE UNIQUE INDEX ux_import_runs_open ON import_runs (school_id) WHERE status IN ('collecting', 'checking', 'ready', 'held', 'applying');
-- Rows to delete (the cleanup job).
CREATE INDEX ix_import_runs_purge ON import_runs (ended_at) WHERE ended_at IS NOT NULL AND rows_purged = 0;

-- n >= 1: a row as it was uploaded; n < 0: a removal the check found. action: NULL (nothing to do), add, remove, error.
CREATE TABLE import_rows (
  run_id       TEXT NOT NULL REFERENCES import_runs (id) ON DELETE CASCADE,
  n            BIGINT NOT NULL,
  course_code  TEXT NOT NULL,
  course_title TEXT NOT NULL,
  kind         TEXT NOT NULL DEFAULT 'member' CHECK (kind IN ('member', 'meeting')),
  role         TEXT CHECK (role IN ('teacher', 'ta', 'student')),
  email        TEXT,
  name         TEXT,
  student_no   TEXT,
  weekday      BIGINT,
  period_from  TEXT,
  period_to    TEXT,
  place        TEXT,
  action       TEXT CHECK (action IN ('add', 'remove', 'error')),
  error        TEXT,
  PRIMARY KEY (run_id, n)
);
CREATE INDEX ix_import_rows_course ON import_rows (run_id, course_code, n);
-- Account deletion takes the address out of staged rows.
CREATE INDEX ix_import_rows_email ON import_rows (email);

CREATE TABLE import_courses (
  run_id         TEXT NOT NULL REFERENCES import_runs (id) ON DELETE CASCADE,
  code           TEXT NOT NULL,
  title          TEXT NOT NULL,
  course_id      TEXT,
  -- missing: a course of the term that the rows do not name. refused: a new course nobody may be made the teacher of.
  state          TEXT NOT NULL CHECK (state IN ('new', 'changed', 'unchanged', 'refused', 'missing')),
  seq            BIGINT NOT NULL,
  -- Order of the list: problems first, then by code. NULL: nothing to show.
  pos            BIGINT,
  added          BIGINT NOT NULL DEFAULT 0,
  removed        BIGINT NOT NULL DEFAULT 0,
  changed        BIGINT NOT NULL DEFAULT 0,
  imported       BIGINT NOT NULL DEFAULT 0,
  row_errors     BIGINT NOT NULL DEFAULT 0,
  errors_json    TEXT NOT NULL DEFAULT '[]',
  over_share     BIGINT NOT NULL DEFAULT 0 CHECK (over_share IN (0, 1)),
  result         TEXT CHECK (result IN ('done', 'failed')),
  result_added   BIGINT,
  result_removed BIGINT,
  result_errors  BIGINT,
  result_error   TEXT,
  PRIMARY KEY (run_id, code)
);
CREATE INDEX ix_import_courses_pos ON import_courses (run_id, pos) WHERE pos IS NOT NULL;
CREATE INDEX ix_import_courses_next ON import_courses (run_id, seq) WHERE result IS NULL AND state IN ('new', 'changed');
-- The course purge.
CREATE INDEX ix_import_courses_course ON import_courses (course_id) WHERE course_id IS NOT NULL;

CREATE TABLE school_terms (
  school_id TEXT NOT NULL REFERENCES schools (id) ON DELETE CASCADE,
  code      TEXT NOT NULL,
  name      TEXT NOT NULL,
  first_day TEXT NOT NULL,
  last_day  TEXT NOT NULL,
  PRIMARY KEY (school_id, code)
);
