-- Exam page protection: the students a teacher lifts the page's limits for (one row per exam and student, kept across runs as
-- SEB exemptions are), and how long each question was worked on and how often it changed (one row per run, student and device).
-- Two new monitor signal kinds (print, multi_screen) and a new clipboard action (drop).
-- CASCADE: the previous release's course purge does not name these tables, and must still work after a rollback.
-- Expand only: new tables and wider CHECKs, which the previous release neither reads nor breaks on.
-- The CHECKs are added NOT VALID, so no row is scanned under the lock; 0042 validates them. Tables and indexes come first: the
-- locks of the ALTERs are kept until the file's transaction ends.
SET LOCAL lock_timeout = '5s';
CREATE TABLE exam_student_rules (
  activity_id TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  user_id     TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  no_limits   BOOLEAN NOT NULL DEFAULT false,
  set_by      TEXT NOT NULL,
  set_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (activity_id, user_id)
);
CREATE TABLE exam_item_activity (
  activity_id   TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  run_no        BIGINT NOT NULL,
  user_id       TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  device_id     TEXT NOT NULL,
  totals        JSONB NOT NULL,   -- {"<item id>": [active ms, changes]}
  total_ms      BIGINT NOT NULL CHECK (total_ms >= 0),
  total_changes BIGINT NOT NULL CHECK (total_changes >= 0),
  received_at   TIMESTAMPTZ NOT NULL,
  PRIMARY KEY (activity_id, run_no, user_id, device_id)
);
CREATE INDEX ix_exam_item_activity_user ON exam_item_activity (user_id);
CREATE INDEX ix_exam_student_rules_user ON exam_student_rules (user_id);
ALTER TABLE exam_monitor_signals DROP CONSTRAINT exam_monitor_signals_kind_check;
ALTER TABLE exam_monitor_signals ADD CONSTRAINT exam_monitor_signals_kind_check
  CHECK (kind IN ('clipboard', 'fullscreen_exit', 'no_fullscreen', 'picker', 'blur', 'multi_window', 'screenshot', 'recording',
                  'print', 'multi_screen')) NOT VALID;
ALTER TABLE exam_monitor_signals DROP CONSTRAINT exam_monitor_signals_action_check;
ALTER TABLE exam_monitor_signals ADD CONSTRAINT exam_monitor_signals_action_check
  CHECK (action IS NULL OR action IN ('paste', 'copy', 'cut', 'drop', 'unsupported')) NOT VALID;
