SET LOCAL lock_timeout = '5s';
-- Published score versions and appeals of an exam (SDD §22.58.5 to §22.58.7). Times are milliseconds. No foreign keys to users or
-- courses, as `score_corrections`: the rows are course records.
-- Expand only: three new tables and a column with a default, which the previous release neither reads nor writes.
ALTER TABLE activities ADD COLUMN appeals_off BIGINT NOT NULL DEFAULT 0 CHECK (appeals_off IN (0, 1));

CREATE TABLE score_versions (
  id            TEXT PRIMARY KEY,
  course_id     TEXT NOT NULL,
  activity_id   TEXT NOT NULL,
  run_no        BIGINT NOT NULL,
  version_no    BIGINT NOT NULL,
  reason        TEXT NOT NULL CHECK (reason IN ('published', 'corrected')),
  correction_id TEXT,
  -- NULL: the exam settled with its results already revealed.
  actor_id      TEXT,
  -- SHA-256 over this version's rows in submission order (services/exams/versions.ts).
  hash          TEXT NOT NULL,
  created_at    BIGINT NOT NULL
);
CREATE UNIQUE INDEX ux_score_versions_no ON score_versions (activity_id, run_no, version_no);
CREATE INDEX ix_score_versions_course ON score_versions (course_id);

CREATE TABLE score_version_rows (
  version_id    TEXT NOT NULL REFERENCES score_versions (id) ON DELETE CASCADE,
  submission_id TEXT NOT NULL,
  user_id       TEXT NOT NULL,
  total         DOUBLE PRECISION,
  -- {item id: score} of the paper, as jsonb text.
  items         TEXT NOT NULL,
  PRIMARY KEY (version_id, submission_id)
);
CREATE INDEX ix_score_version_rows_submission ON score_version_rows (submission_id);
CREATE INDEX ix_score_version_rows_user ON score_version_rows (user_id);

CREATE TABLE score_appeals (
  id              TEXT PRIMARY KEY,
  course_id       TEXT NOT NULL,
  activity_id     TEXT NOT NULL,
  run_no          BIGINT NOT NULL,
  item_id         TEXT NOT NULL,
  submission_id   TEXT NOT NULL,
  user_id         TEXT NOT NULL,
  category        TEXT NOT NULL CHECK (category IN ('key', 'grading', 'other')),
  body            TEXT NOT NULL,
  status          TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'accepted', 'rejected')),
  answer_body     TEXT,
  answered_by     TEXT,
  -- The question's score when it was answered: another appeal only once it differs.
  score_at_answer DOUBLE PRECISION,
  created_at      BIGINT NOT NULL,
  answered_at     BIGINT
);
CREATE UNIQUE INDEX ux_score_appeals_open ON score_appeals (activity_id, run_no, item_id, user_id) WHERE status = 'open';
CREATE INDEX ix_score_appeals_activity ON score_appeals (activity_id, run_no, user_id);
CREATE INDEX ix_score_appeals_course ON score_appeals (course_id, status);
CREATE INDEX ix_score_appeals_user ON score_appeals (user_id);
