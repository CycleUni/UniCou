SET LOCAL lock_timeout = '5s';
-- Deleting a question deletes its review progress (ON DELETE CASCADE): without this every question deleted reads the whole table, and
-- saving an activity that is not open yet deletes all of its questions and writes them again.
CREATE INDEX ix_review_states_item ON review_states (item_id);
