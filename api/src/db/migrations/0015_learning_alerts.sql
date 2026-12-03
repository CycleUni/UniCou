-- Learning alerts 學習預警 (T-ALT-01～05, SDD §22.20). The daily cron evaluates each active course against its rules
-- and writes one row per (course, student, rule): a rule that keeps firing never alerts twice. When the condition
-- clears the row gets cleared_at; if it fires again later the same row is re-opened (a new episode, notified again).
-- Students never see these rows (no labelling); the teacher may send one care message per episode.

-- The department a course is reported under in the school's alert statistics (free text, set by the teacher).
ALTER TABLE courses ADD COLUMN department TEXT;

-- Per-course rules (validated by the API). No row = the defaults, all rules on.
CREATE TABLE alert_settings (
  course_id   TEXT PRIMARY KEY NOT NULL REFERENCES courses (id),
  config_json TEXT NOT NULL,
  rev         INTEGER NOT NULL DEFAULT 0,
  updated_by  TEXT,
  updated_at  INTEGER NOT NULL
);

CREATE TABLE learning_alerts (
  id            TEXT PRIMARY KEY NOT NULL,
  course_id     TEXT NOT NULL REFERENCES courses (id),
  user_id       TEXT NOT NULL REFERENCES users (id),
  rule          TEXT NOT NULL CHECK (rule IN ('consecutive_absence', 'absence_rate', 'answer_rate', 'grade', 'overdue_homework')),
  -- The measured value when it last fired (count, percent or score), for display and reports.
  value         REAL NOT NULL,
  threshold     REAL NOT NULL,
  status        TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'cared', 'resolved')),
  note          TEXT,
  triggered_at  INTEGER NOT NULL,
  -- Last daily run that still saw the condition; cleared_at = the first run that no longer did.
  checked_at    INTEGER NOT NULL,
  cleared_at    INTEGER,
  handled_by    TEXT,
  handled_at    INTEGER,
  care_sent_at  INTEGER,
  -- Episodes so far (1 on insert, +1 per re-open): keys the push dedupe and the care-message limit.
  episode       INTEGER NOT NULL DEFAULT 1,
  rev           INTEGER NOT NULL DEFAULT 0,
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL
);
CREATE UNIQUE INDEX ux_la_course_user_rule ON learning_alerts (course_id, user_id, rule);
CREATE INDEX ix_la_course_status ON learning_alerts (course_id, status, triggered_at DESC);
CREATE INDEX ix_la_triggered ON learning_alerts (triggered_at);
