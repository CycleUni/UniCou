-- Misconception tag of an answer option (SDD §22.41.1): what a student who picks this wrong option has probably
-- misunderstood. Course staff only: never sent to students. NULL = not tagged. Additive only: safe to apply before the
-- new Worker is deployed.
ALTER TABLE item_options ADD COLUMN misconception TEXT;
