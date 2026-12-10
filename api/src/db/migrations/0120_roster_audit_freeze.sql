-- 加退選對帳、試聽生、名單凍結（SDD §22.43，P1-17）。Additive only: safe to apply before the new Worker is deployed.
-- 試聽生 stays an ordinary `student` member (they answer, check in and hand in like anyone else) and is left out of
-- every scoring statistic.
ALTER TABLE course_members ADD COLUMN auditing INTEGER NOT NULL DEFAULT 0 CHECK (auditing IN (0, 1));

-- One row per freeze of a course's official roster; unfreezing only fills the two unfrozen_* columns, so the history
-- stays. At most one open freeze per course. student_ids_json is the official roster at that moment (ids only).
CREATE TABLE roster_freezes (
  id               TEXT PRIMARY KEY NOT NULL,
  course_id        TEXT NOT NULL REFERENCES courses (id),
  frozen_at        INTEGER NOT NULL,
  frozen_by        TEXT NOT NULL,
  student_count    INTEGER NOT NULL,
  student_ids_json TEXT NOT NULL,
  unfrozen_at      INTEGER,
  unfrozen_by      TEXT
);
CREATE UNIQUE INDEX ux_roster_freezes_open ON roster_freezes (course_id) WHERE unfrozen_at IS NULL;
CREATE INDEX ix_roster_freezes_course ON roster_freezes (course_id, frozen_at DESC);

-- What one roster import or school sync changed. `applied` = 0 when the roster was frozen and nothing was changed.
-- Entries name accounts by id; only a student who was not added (frozen) is recorded by e-mail and student number.
CREATE TABLE roster_diffs (
  id            TEXT PRIMARY KEY NOT NULL,
  course_id     TEXT NOT NULL REFERENCES courses (id),
  source        TEXT NOT NULL CHECK (source IN ('import', 'sync')),
  applied       INTEGER NOT NULL DEFAULT 1 CHECK (applied IN (0, 1)),
  added_json    TEXT NOT NULL DEFAULT '[]',
  removed_json  TEXT NOT NULL DEFAULT '[]',
  missing_json  TEXT NOT NULL DEFAULT '[]',
  created_by    TEXT NOT NULL,
  created_at    INTEGER NOT NULL
);
CREATE INDEX ix_roster_diffs_course ON roster_diffs (course_id, created_at DESC);
