-- Exam dates a student writes down for their own countdown (SDD §22.52.3). Private to them. Additive only.
CREATE TABLE study_exams (
  id         TEXT PRIMARY KEY,
  user_id    TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  title      TEXT NOT NULL,
  exam_at    INTEGER NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE INDEX ix_study_exams_user ON study_exams (user_id, exam_at);
