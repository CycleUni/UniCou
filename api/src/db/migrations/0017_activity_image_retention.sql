-- Photo answers are kept for a limited time (SDD 12.6): one year after the activity closes, unless staff keep them longer
-- (at most two years). Only the pictures go; answers, notes and marks stay. A row exists only once something happened for
-- the activity: staff kept the pictures longer (keep_until) or the 30-day notice went out (notified_at).
-- Expand only: a new table, which the previous release ignores.
CREATE TABLE activity_image_retention (
  activity_id TEXT PRIMARY KEY,
  keep_until BIGINT,
  notified_at BIGINT
);
