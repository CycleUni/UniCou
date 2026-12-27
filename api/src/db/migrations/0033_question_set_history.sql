-- Practice history of personal question sets (SDD §22.99): the newest rounds, newest first, as
-- [{id, at, scored, right, only_wrong, via}]. NULL = none recorded. It lives in the row, so deleting, clearing and merging take it along.
-- Expand only: a nullable column without a default, which the previous release neither reads nor writes.
ALTER TABLE question_sets ADD COLUMN history_json JSONB;
