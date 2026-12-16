-- Account merges UniCou refused (UniAuth's account.merged, SDD §22.37): course staff see why and when to try again.
-- One row per UniAuth merge request (a redelivered event inserts nothing). Ids only, no foreign keys: either account may
-- be gone later. Purged by the hourly cleanup after MERGE_REFUSAL_RETENTION. Additive only: safe to apply before the new
-- Worker is deployed.
CREATE TABLE merge_refusals (
  request_id   TEXT PRIMARY KEY,
  from_user_id TEXT NOT NULL,
  to_user_id   TEXT NOT NULL,
  reason       TEXT NOT NULL,
  created_at   INTEGER NOT NULL
);
CREATE INDEX ix_merge_refusals_from ON merge_refusals (from_user_id);
CREATE INDEX ix_merge_refusals_to ON merge_refusals (to_user_id);
CREATE INDEX ix_merge_refusals_created ON merge_refusals (created_at);
