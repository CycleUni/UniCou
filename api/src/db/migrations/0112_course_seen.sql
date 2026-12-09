-- Course tab counts (SDD §22.24 addendum): when a member last opened a course tab whose count is "new since you
-- looked" (discussions). Announcements keep their per-item reads; assignments and exams count what is still to do.
CREATE TABLE course_seen (
  user_id   TEXT    NOT NULL,
  course_id TEXT    NOT NULL,
  tab       TEXT    NOT NULL CHECK (tab IN ('discussions')),
  seen_at   INTEGER NOT NULL,
  PRIMARY KEY (user_id, course_id, tab)
);
