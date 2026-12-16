-- Spaced review of missed questions (SDD §22.52). The queue itself is derived from settled answers; a row only
-- appears once the student has reviewed a question and overrides its next date. Additive only: safe to apply before
-- the new Worker is deployed.
CREATE TABLE review_states (
  user_id     TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  item_id     TEXT NOT NULL REFERENCES activity_items (id) ON DELETE CASCADE,
  -- The run whose answer is being reviewed: a reset activity starts over.
  run_no      INTEGER NOT NULL,
  step        INTEGER NOT NULL CHECK (step >= 0),
  due_at      INTEGER,          -- NULL = learned, not asked again
  reviewed_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, item_id)
);

-- When the one daily study reminder goes out (Asia/Taipei hour). Whether it goes out at all is the `study_reminder`
-- notification preference, off until the student turns it on.
CREATE TABLE study_reminders (
  user_id       TEXT PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
  hour          INTEGER NOT NULL CHECK (hour BETWEEN 0 AND 23),
  last_sent_day TEXT,           -- 'YYYY-MM-DD' (Asia/Taipei): at most one a day
  updated_at    INTEGER NOT NULL
);
CREATE INDEX ix_study_reminders_hour ON study_reminders (hour);
