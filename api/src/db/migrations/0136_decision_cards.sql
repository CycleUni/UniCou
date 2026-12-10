-- The card a teacher gets when they stop a choice question to decide what to do next (SDD §22.57.2): the class totals
-- it was computed from, the recommendation (and two shadow ones), what the teacher did, and how the follow-up question
-- went. Totals only, no user ids. One row per time the question was opened (a re-open keeps `run_no`) and voting round.
-- Additive only: safe to apply before the new Worker is deployed.
CREATE TABLE decision_cards (
  activity_id                    TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  run_no                         INTEGER NOT NULL,
  opened_at                      INTEGER NOT NULL,
  round                          INTEGER NOT NULL CHECK (round IN (1, 2)),
  session_id                     TEXT,
  question_id                    TEXT NOT NULL,
  closed_at                      INTEGER NOT NULL,
  thresholds_version             TEXT NOT NULL,
  preset_id                      TEXT NOT NULL,
  n_eligible                     INTEGER NOT NULL,
  n_roster                       INTEGER NOT NULL,
  n_answered                     INTEGER NOT NULL,
  n_correct                      INTEGER NOT NULL,
  correct_rate                   REAL,
  correct_rate_roster            REAL,
  max_distractor_option_id       TEXT,
  max_distractor_rate_answered   REAL,
  max_distractor_rate_roster     REAL,
  nonresponse_rate               REAL,
  sure_wrong                     INTEGER,
  confidence                     TEXT NOT NULL,
  recommendation_global          TEXT NOT NULL,
  recommendation_shadow_explore  TEXT NOT NULL,
  recommendation_shadow_strict   TEXT NOT NULL,
  recommendation_effective       TEXT NOT NULL,
  teacher_action                 TEXT CHECK (teacher_action IN ('accepted', 'changed', 'ignored')),
  teacher_chosen_action          TEXT CHECK (teacher_chosen_action IN ('discuss', 'verify', 'advance')),
  override_reason                TEXT,
  acted_at                       INTEGER,
  verify_activity_id             TEXT REFERENCES activities (id) ON DELETE SET NULL,
  verify_run_no                  INTEGER,
  repair_answered                INTEGER,
  repair_correct_rate            REAL,
  repair_cluster_rate            REAL,
  repair_verdict                 TEXT CHECK (repair_verdict IN ('repaired', 'not_repaired', 'insufficient_data')),
  verified_at                    INTEGER,
  PRIMARY KEY (activity_id, run_no, opened_at, round)
);
CREATE INDEX ix_decision_cards_verify ON decision_cards (verify_activity_id) WHERE verify_activity_id IS NOT NULL;
