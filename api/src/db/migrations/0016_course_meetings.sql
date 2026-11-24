-- UniCou migration 0016 — course meeting times for the timetable (SDD §8.3 課程與名單, §22.10).
-- Wall-clock times in Asia/Taipei (same convention as attendance_schedules); weekday 0 = Sunday … 6 = Saturday.
-- The whole set is replaced by PUT /courses/{cid}/meetings; overlap and count limits are checked in zod.

CREATE TABLE course_meetings (
  id         TEXT PRIMARY KEY NOT NULL,
  course_id  TEXT NOT NULL REFERENCES courses (id) ON DELETE CASCADE,
  weekday    INTEGER NOT NULL CHECK (weekday BETWEEN 0 AND 6),
  start_time TEXT NOT NULL CHECK (length(start_time) = 5 AND start_time GLOB '[0-2][0-9]:[0-5][0-9]' AND start_time <= '23:59'),
  end_time   TEXT NOT NULL CHECK (length(end_time) = 5 AND end_time GLOB '[0-2][0-9]:[0-5][0-9]' AND end_time <= '23:59'),
  location   TEXT CHECK (location IS NULL OR length(location) <= 50),
  sort       INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  CHECK (end_time > start_time)
);
CREATE INDEX ix_cmt_course ON course_meetings (course_id, weekday, start_time);
