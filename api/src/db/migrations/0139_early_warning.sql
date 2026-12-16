-- Early-warning draft decisions (P1-28, SDD §22.60). Additive only: safe to apply before the new Worker is deployed.
-- One row per (course, student) the teacher has decided on; a student still waiting for a decision has no row.
CREATE TABLE early_warning_reviews (
  id           TEXT PRIMARY KEY NOT NULL,
  course_id    TEXT NOT NULL,
  user_id      TEXT NOT NULL,
  decision     TEXT NOT NULL CHECK (decision IN ('confirmed', 'excluded')),
  -- The reasons and the records behind them as they stood when the teacher decided.
  reasons_json TEXT NOT NULL,
  -- What the teacher wants the tutor to know; goes on the hand-off sheet.
  note         TEXT,
  decided_by   TEXT NOT NULL,
  decided_at   INTEGER NOT NULL
);
CREATE UNIQUE INDEX ux_early_warning_reviews_student ON early_warning_reviews (course_id, user_id);
