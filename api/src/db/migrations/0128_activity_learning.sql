-- Per-question teaching settings (SDD §22.49): whether answers carry a confidence level, and which question checks that
-- the idea transfers after peer discussion. No row = both off. Additive only: safe to apply before the new Worker is
-- deployed.
CREATE TABLE activity_learning (
  activity_id          TEXT PRIMARY KEY REFERENCES activities (id) ON DELETE CASCADE,
  confidence           INTEGER NOT NULL DEFAULT 0 CHECK (confidence IN (0, 1)),
  transfer_activity_id TEXT REFERENCES activities (id) ON DELETE SET NULL,
  updated_at           INTEGER NOT NULL
);
