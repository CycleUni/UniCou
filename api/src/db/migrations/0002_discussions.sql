-- Course discussion board and private messages to the teacher (T-FBK-02 一對一回覆, T-FBK-04, S-FBK-03; SDD §22.24).

-- Students may write to the teachers only while this is on (the teacher switches it in the discussion tab).
ALTER TABLE courses ADD COLUMN messages_open INTEGER NOT NULL DEFAULT 0 CHECK (messages_open IN (0, 1));

-- Topics staff open for the class; members reply while replies_open.
CREATE TABLE discussion_topics (
  id           TEXT PRIMARY KEY NOT NULL,
  course_id    TEXT NOT NULL REFERENCES courses (id),
  title        TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 100),
  body         TEXT NOT NULL DEFAULT '' CHECK (length(body) <= 5000),
  author_id    TEXT NOT NULL REFERENCES users (id),
  replies_open INTEGER NOT NULL DEFAULT 1 CHECK (replies_open IN (0, 1)),
  created_at   INTEGER NOT NULL,
  updated_at   INTEGER NOT NULL,
  deleted_at   INTEGER
);
CREATE INDEX ix_dt_course ON discussion_topics (course_id, created_at DESC) WHERE deleted_at IS NULL;

CREATE TABLE discussion_replies (
  id         TEXT PRIMARY KEY NOT NULL,
  topic_id   TEXT NOT NULL REFERENCES discussion_topics (id),
  author_id  TEXT NOT NULL REFERENCES users (id),
  body       TEXT NOT NULL CHECK (length(body) BETWEEN 1 AND 2000),
  created_at INTEGER NOT NULL,
  deleted_at INTEGER
);
CREATE INDEX ix_dr_topic ON discussion_replies (topic_id, created_at) WHERE deleted_at IS NULL;

-- One thread per student per course, between the student and the course's staff.
CREATE TABLE course_messages (
  id         TEXT PRIMARY KEY NOT NULL,
  course_id  TEXT NOT NULL REFERENCES courses (id),
  student_id TEXT NOT NULL REFERENCES users (id),
  sender_id  TEXT NOT NULL REFERENCES users (id),
  body       TEXT NOT NULL CHECK (length(body) BETWEEN 1 AND 2000),
  created_at INTEGER NOT NULL
);
CREATE INDEX ix_cm_thread ON course_messages (course_id, student_id, created_at);
