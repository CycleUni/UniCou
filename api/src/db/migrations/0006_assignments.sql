-- UniCou migration 0006 — assignments (SDD §8.3 作業, §11.3; T-HW-01, S-HW-01).
CREATE TABLE assignments (
  id         TEXT PRIMARY KEY NOT NULL,
  course_id  TEXT NOT NULL REFERENCES courses (id),
  title      TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  body       TEXT NOT NULL DEFAULT '' CHECK (length(body) <= 10000),
  due_at     INTEGER,
  status     TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'published', 'closed')),
  rev        INTEGER NOT NULL DEFAULT 0,
  created_by TEXT NOT NULL REFERENCES users (id),
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted_at INTEGER
);
CREATE INDEX ix_hw_course ON assignments (course_id, due_at);

CREATE TABLE assignment_submissions (
  assignment_id TEXT NOT NULL REFERENCES assignments (id),
  user_id       TEXT NOT NULL REFERENCES users (id),
  file_id       TEXT NOT NULL REFERENCES files (id),
  submitted_at  INTEGER NOT NULL,
  version       INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
  PRIMARY KEY (assignment_id, user_id)
);
