-- UniCou migration 0017 — class periods (節次) for the timetable (SDD §8.3, §22.10).
-- A period table is a JSON array [{label, start_time, end_time}] (Asia/Taipei wall clock, validated in zod).
-- Resolution: course → school default (platform_settings 'school.periods') → built-in (POLICY BUILTIN_PERIODS);
-- a user's personal table resolves user → school → built-in and never changes a course's times.
-- Meetings now store period indices (0-based, inclusive) into the course's effective table; times are derived.

CREATE TABLE platform_settings (
  key        TEXT PRIMARY KEY NOT NULL,
  value_json TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  updated_by TEXT
);

ALTER TABLE courses ADD COLUMN periods_json TEXT;
ALTER TABLE users ADD COLUMN periods_json TEXT;

-- Rebuild course_meetings with period indices. Existing rows are mapped onto the built-in table:
--   period_from = first period whose end is after start_time (the period containing it, or the next one);
--                 the last period when start_time is after the whole day;
--   period_to   = last period ending at or before end_time, but never before period_from.
CREATE TABLE course_meetings_new (
  id          TEXT PRIMARY KEY NOT NULL,
  course_id   TEXT NOT NULL REFERENCES courses (id) ON DELETE CASCADE,
  weekday     INTEGER NOT NULL CHECK (weekday BETWEEN 0 AND 6),
  period_from INTEGER NOT NULL CHECK (period_from BETWEEN 0 AND 19),
  period_to   INTEGER NOT NULL CHECK (period_to BETWEEN 0 AND 19),
  location    TEXT CHECK (location IS NULL OR length(location) <= 50),
  sort        INTEGER NOT NULL DEFAULT 0,
  created_at  INTEGER NOT NULL,
  CHECK (period_to >= period_from)
);

INSERT INTO course_meetings_new (id, course_id, weekday, period_from, period_to, location, sort, created_at)
WITH p (idx, s, e) AS (
  VALUES (0, '08:10', '09:00'), (1, '09:10', '10:00'), (2, '10:20', '11:10'), (3, '11:20', '12:10'),
         (4, '12:20', '13:10'), (5, '13:20', '14:10'), (6, '14:20', '15:10'), (7, '15:30', '16:20'),
         (8, '16:30', '17:20'), (9, '17:30', '18:20'), (10, '18:25', '19:15'), (11, '19:20', '20:10'),
         (12, '20:15', '21:05'), (13, '21:10', '22:00')
),
f AS (
  SELECT m.*, COALESCE((SELECT MIN(idx) FROM p WHERE p.e > m.start_time), 13) AS pf FROM course_meetings m
)
SELECT id, course_id, weekday, pf, MAX(pf, COALESCE((SELECT MAX(idx) FROM p WHERE p.e <= f.end_time), pf)), location, sort, created_at
  FROM f;

DROP TABLE course_meetings;
ALTER TABLE course_meetings_new RENAME TO course_meetings;
CREATE INDEX ix_cmt_course ON course_meetings (course_id, weekday, period_from);
