-- 回饋先行 (P1-26 pilot, SDD §22.61): a teacher may, assignment by assignment, show students their written feedback
-- before the score. Additive only: safe to apply before the new Worker is deployed. A row here = switched on.
CREATE TABLE assignment_reveals (
  assignment_id  TEXT PRIMARY KEY NOT NULL,
  -- Students respond (and revise) before this; from then on every score of the assignment is visible to its owner.
  until_at       INTEGER NOT NULL,
  allow_revision INTEGER NOT NULL DEFAULT 0 CHECK (allow_revision IN (0, 1)),
  reminded_at    INTEGER,
  enabled_by     TEXT NOT NULL,
  created_at     INTEGER NOT NULL
);

-- One row per student who opened the feedback; `responded_at` set once, and never again. Kept when the switch is turned off.
CREATE TABLE assignment_reveal_replies (
  assignment_id    TEXT NOT NULL,
  user_id          TEXT NOT NULL,
  opened_at        INTEGER NOT NULL,
  responded_at     INTEGER,
  -- The line of feedback the student chose to work on, as it read then.
  point            TEXT,
  note             TEXT NOT NULL DEFAULT '',
  -- The submission the response was about, and the revised file (optional). Neither is ever deleted by a resubmission.
  original_file_id TEXT,
  revision_file_id TEXT,
  result           TEXT CHECK (result IN ('accepted', 'rejected')),
  resolved_by      TEXT,
  resolved_at      INTEGER,
  PRIMARY KEY (assignment_id, user_id)
);
CREATE INDEX ix_assignment_reveal_replies_user ON assignment_reveal_replies (user_id);
