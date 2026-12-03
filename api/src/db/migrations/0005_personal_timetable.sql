-- Classes a user adds to their own timetable by hand (SDD §22.10): anything the courses they joined do not
-- cover, until school SSO / course import exists. Same period-range model as course_meetings, against the
-- user's own effective period table (personal → school → built-in).
CREATE TABLE personal_timetable_entries (
  id          TEXT PRIMARY KEY,
  user_id     TEXT NOT NULL REFERENCES users(id),
  title       TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 100),
  weekday     INTEGER NOT NULL CHECK (weekday BETWEEN 0 AND 6),
  period_from INTEGER NOT NULL CHECK (period_from >= 0),
  period_to   INTEGER NOT NULL CHECK (period_to >= period_from),
  location    TEXT CHECK (location IS NULL OR length(location) <= 50),
  teacher     TEXT CHECK (teacher IS NULL OR length(teacher) <= 50),
  sort        INTEGER NOT NULL DEFAULT 0,
  created_at  INTEGER NOT NULL
);
CREATE INDEX ix_pte_user ON personal_timetable_entries (user_id, weekday, period_from);
