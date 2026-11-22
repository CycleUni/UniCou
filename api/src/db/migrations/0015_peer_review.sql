-- UniCou migration 0015 — peer review (SDD §8.3 同儕互評 v1.1; T-PEER-01～04, S-PEER-01～02, D-01).
-- Deviation from §8.3: peer_targets and peer_reviews carry `run_no` (like submissions / responses), so a
-- cleared run (T-LIVE-13) keeps its reviews apart from the next one and the settle verification can count
-- exactly the run it flushed. The mode (inter / intra group) lives in activities.settings_json ($.peer_mode).

CREATE TABLE peer_criteria (
  id                TEXT PRIMARY KEY NOT NULL,
  activity_id       TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  sort              INTEGER NOT NULL DEFAULT 0,
  name              TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 50),
  -- D-01: scores run 1..max_score, max_score 1..30 (default 10).
  max_score         INTEGER NOT NULL DEFAULT 10 CHECK (max_score BETWEEN 1 AND 30),
  -- Optional per-score descriptions (T-PEER-02): JSON array, index 0 describes score 1.
  descriptions_json TEXT,
  rating_enabled    INTEGER NOT NULL DEFAULT 1 CHECK (rating_enabled IN (0, 1)),
  comment_enabled   INTEGER NOT NULL DEFAULT 1 CHECK (comment_enabled IN (0, 1)),
  CHECK (rating_enabled = 1 OR comment_enabled = 1)
);
CREATE INDEX ix_pc_activity ON peer_criteria (activity_id, sort);

-- Presenting groups (T-PEER-03): one row per time a group was opened for review; closed_at NULL = open.
-- Written by the CourseLive DO when the activity settles (SDD §10.3), never while it is open.
CREATE TABLE peer_targets (
  activity_id TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  run_no      INTEGER NOT NULL DEFAULT 1,
  group_id    TEXT NOT NULL,
  opened_at   INTEGER NOT NULL,
  closed_at   INTEGER,
  PRIMARY KEY (activity_id, group_id, opened_at)
);
CREATE UNIQUE INDEX ux_pt_open ON peer_targets (activity_id, group_id) WHERE closed_at IS NULL;

-- One row per reviewer × target × criterion. Target is a group (inter) or a teammate (intra).
CREATE TABLE peer_reviews (
  id              TEXT PRIMARY KEY NOT NULL,
  activity_id     TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  run_no          INTEGER NOT NULL DEFAULT 1,
  reviewer_id     TEXT NOT NULL,
  target_group_id TEXT,
  target_user_id  TEXT,
  criterion_id    TEXT NOT NULL,
  score           INTEGER CHECK (score IS NULL OR score BETWEEN 1 AND 30),
  comment         TEXT CHECK (comment IS NULL OR length(comment) <= 1000),
  submitted_at    INTEGER NOT NULL,
  rev             INTEGER NOT NULL DEFAULT 1,
  CHECK ((target_group_id IS NULL) <> (target_user_id IS NULL))
);
CREATE UNIQUE INDEX ux_pr ON peer_reviews (activity_id, run_no, reviewer_id, COALESCE(target_group_id, target_user_id), criterion_id);
CREATE INDEX ix_pr_activity ON peer_reviews (activity_id, run_no, submitted_at);
