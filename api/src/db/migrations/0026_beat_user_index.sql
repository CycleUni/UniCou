SET LOCAL lock_timeout = '5s';
-- As 0025, for deleting an account.
CREATE INDEX ix_emb_user ON exam_monitor_beats (user_id);
