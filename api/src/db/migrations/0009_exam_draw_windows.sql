-- Per-student draws and individual extensions / make-up windows (T-EXAM-13, T-EXAM-14; SDD §22.32).
-- 1) Activities: when the class period ended (an exam may stay open for students with an extension), the first time
--    this run was revealed (a revealed run never gets new or longer windows, even after un-revealing), and the
--    restricted make-up reopen marker (JSON {"user_ids": [...]}: whose rows the CourseLive DO holds; NULL otherwise).
ALTER TABLE activities ADD COLUMN general_ended_at INTEGER;
ALTER TABLE activities ADD COLUMN first_revealed_at INTEGER;
ALTER TABLE activities ADD COLUMN makeup_base_json TEXT;
-- Runs revealed before this migration count as revealed.
UPDATE activities SET first_revealed_at = COALESCE(closed_at, updated_at) WHERE revealed = 1;
-- Every settled exam's class period ended when it closed.
UPDATE activities SET general_ended_at = closed_at WHERE kind = 'exam' AND status = 'closed' AND closed_at IS NOT NULL;
-- 2) Draw group of an exam item (NULL = fixed item). The groups themselves ({key, title?, pick}) live in
--    activities.settings_json $.draw_groups; items name their group by key so a copy keeps the link.
ALTER TABLE activity_items ADD COLUMN draw_group TEXT;
-- 3) The paper's items (fixed + drawn, original order) as a JSON array of item ids: drawn by the DO when the paper is
--    opened, flushed with the submission and never overwritten (COALESCE, like order_seed). Authoritative.
ALTER TABLE submissions ADD COLUMN assigned_json TEXT;
-- 4) Index of drawn items per student (statistics / grading lookups), rebuilt from submissions.assigned_json by the
--    flush verify batch. Drawn items only; fixed items are not listed.
CREATE TABLE exam_item_assignments (
  activity_id TEXT NOT NULL,
  run_no      INTEGER NOT NULL,
  user_id     TEXT NOT NULL,
  item_id     TEXT NOT NULL,
  draw_group  TEXT NOT NULL,
  PRIMARY KEY (activity_id, run_no, user_id, item_id)
);
CREATE INDEX ix_eia_item ON exam_item_assignments (activity_id, run_no, item_id);
-- 5) Individual windows: one row per student and run. Extension (extra seconds or a percentage of the duration, at most
--    one) applies to the class period; a make-up is an absolute [starts, ends] window. At least one of the two.
CREATE TABLE exam_windows (
  id               TEXT PRIMARY KEY,
  activity_id      TEXT NOT NULL,
  run_no           INTEGER NOT NULL,
  user_id          TEXT NOT NULL,
  extra_sec        INTEGER CHECK (extra_sec IS NULL OR extra_sec BETWEEN 1 AND 10800),
  multiplier_pct   INTEGER CHECK (multiplier_pct IS NULL OR (multiplier_pct BETWEEN 110 AND 300 AND multiplier_pct % 5 = 0)),
  makeup_starts_at INTEGER,
  makeup_ends_at   INTEGER,
  reason           TEXT NOT NULL CHECK (reason IN ('accommodation', 'leave', 'other')),
  note             TEXT,
  created_by       TEXT NOT NULL,
  created_at       INTEGER NOT NULL,
  updated_at       INTEGER NOT NULL,
  rev              INTEGER NOT NULL DEFAULT 1,
  CHECK (extra_sec IS NULL OR multiplier_pct IS NULL),
  CHECK ((makeup_starts_at IS NULL) = (makeup_ends_at IS NULL)),
  CHECK (makeup_starts_at IS NULL OR makeup_ends_at > makeup_starts_at),
  CHECK (extra_sec IS NOT NULL OR multiplier_pct IS NOT NULL OR makeup_starts_at IS NOT NULL)
);
CREATE UNIQUE INDEX ux_exam_windows_user ON exam_windows (activity_id, run_no, user_id);
CREATE INDEX ix_exam_windows_starts ON exam_windows (makeup_starts_at);
CREATE INDEX ix_exam_windows_ends ON exam_windows (makeup_ends_at);
CREATE INDEX ix_exam_windows_user ON exam_windows (user_id);
