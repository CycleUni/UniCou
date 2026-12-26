SET LOCAL lock_timeout = '5s';
-- The next scheduled opening is also looked for among the activities that are ready.
DROP INDEX ix_act_scheduled;
CREATE INDEX ix_act_scheduled ON activities (scheduled_open_at)
  WHERE status IN ('scheduled', 'ready') AND scheduled_open_at IS NOT NULL;
