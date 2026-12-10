-- Whether a choice question asks for an optional one-line reason (SDD §22.54.3). A row = on. The reasons themselves
-- live inside responses.answer_json. Additive only: safe to apply before the new Worker is deployed.
CREATE TABLE activity_explain (
  activity_id TEXT PRIMARY KEY REFERENCES activities (id) ON DELETE CASCADE,
  updated_at  INTEGER NOT NULL
);
