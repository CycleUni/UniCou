-- Retroactive corrections of a scored exam (P1-24 minimal version, SDD §22.58). Additive only: safe to apply before the
-- new Worker is deployed.
-- 整題送分: the run in which everyone gets this item's full points (NULL = scored by its key). A later run starts without it.
ALTER TABLE activity_items ADD COLUMN full_credit_run INTEGER;

-- One row per applied correction: what changed, who did it and why. Never updated or deleted by the application.
CREATE TABLE score_corrections (
  id              TEXT PRIMARY KEY NOT NULL,
  course_id       TEXT NOT NULL,
  activity_id     TEXT NOT NULL,
  item_id         TEXT NOT NULL,
  run_no          INTEGER NOT NULL,
  op              TEXT NOT NULL CHECK (op IN ('set_key', 'add_accepted', 'full_credit')),
  key_before_json TEXT NOT NULL,
  key_after_json  TEXT NOT NULL,
  reason          TEXT NOT NULL,
  roster_frozen   INTEGER NOT NULL DEFAULT 0 CHECK (roster_frozen IN (0, 1)),
  actor_id        TEXT NOT NULL,
  -- The request's Idempotency-Key and a hash of what it asked for: a resend returns this row instead of applying again.
  idem_key        TEXT NOT NULL,
  request_hash    TEXT NOT NULL,
  created_at      INTEGER NOT NULL
);
CREATE UNIQUE INDEX ux_score_corrections_idem ON score_corrections (activity_id, idem_key);
CREATE INDEX ix_score_corrections_activity ON score_corrections (activity_id, created_at DESC);

-- Each paper the correction touched: the item's score and the paper's total, before and after.
CREATE TABLE score_correction_changes (
  correction_id     TEXT NOT NULL REFERENCES score_corrections (id) ON DELETE CASCADE,
  submission_id     TEXT NOT NULL,
  user_id           TEXT NOT NULL,
  response_id       TEXT,
  item_before       REAL,
  item_after        REAL,
  total_before      REAL,
  total_after       REAL,
  -- The hand-given score the teacher chose to replace, and who had given it (both NULL = no hand grade replaced).
  replaced_manual   REAL,
  replaced_graded_by TEXT,
  PRIMARY KEY (correction_id, submission_id)
);
CREATE INDEX ix_score_correction_changes_user ON score_correction_changes (user_id);
