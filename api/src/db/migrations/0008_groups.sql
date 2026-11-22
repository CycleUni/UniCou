-- UniCou migration 0008 — default course groups (SDD §8.3 groups / group_members; T-ROS-08～10, S-ROS-01).

CREATE TABLE groups (
  id         TEXT PRIMARY KEY NOT NULL,
  course_id  TEXT NOT NULL REFERENCES courses (id),
  name       TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 30),
  sort       INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  deleted_at INTEGER
);
CREATE UNIQUE INDEX ux_groups_name ON groups (course_id, name) WHERE deleted_at IS NULL;
CREATE INDEX ix_groups_course ON groups (course_id, sort) WHERE deleted_at IS NULL;

CREATE TABLE group_members (
  group_id  TEXT NOT NULL REFERENCES groups (id),
  user_id   TEXT NOT NULL REFERENCES users (id),
  -- Redundant copy of groups.course_id so one student belongs to at most one group per course.
  course_id TEXT NOT NULL REFERENCES courses (id),
  PRIMARY KEY (group_id, user_id)
);
CREATE UNIQUE INDEX ux_gm_course_user ON group_members (course_id, user_id);
