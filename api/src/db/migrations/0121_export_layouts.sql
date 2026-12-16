-- 校務匯出格式（SDD §22.43，P1-10）：one saved column layout per course, export kind and teacher; user_id '' is the
-- course's shared one. Additive only: safe to apply before the new Worker is deployed.
CREATE TABLE export_layouts (
  course_id   TEXT NOT NULL REFERENCES courses (id),
  kind        TEXT NOT NULL,
  user_id     TEXT NOT NULL DEFAULT '',
  config_json TEXT NOT NULL,
  updated_by  TEXT NOT NULL,
  updated_at  INTEGER NOT NULL,
  PRIMARY KEY (course_id, kind, user_id)
);
