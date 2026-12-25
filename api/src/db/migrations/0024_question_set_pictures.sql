-- Pictures in personal question sets (SDD §22.95): files.purpose gets 'set_media' (course_id stays NULL, r2_key
-- u/{userId}/set_media/{id}). The new CHECK is NOT VALID, so no row is read while the ALTERs hold ACCESS EXCLUSIVE on the live
-- table; 0025 validates it in a transaction of its own.
-- The index is for the daily cleanup, which reads the oldest set_media files. It is built before the ALTERs: building it reads the
-- whole table, and up to there only writers wait.
-- question_sets.last_viewed_at / clear_notified_at are for a later task; nothing reads them yet.
-- Expand only: an index, a wider CHECK and nullable/defaulted columns, which the previous release neither reads nor breaks on.
CREATE INDEX ix_files_set_media_committed ON files (committed_at) WHERE purpose = 'set_media' AND status = 'committed';
ALTER TABLE files DROP CONSTRAINT files_purpose_check;
ALTER TABLE files ADD CONSTRAINT files_purpose_check
  CHECK (purpose IN ('item_media', 'option_media', 'answer_image', 'announcement', 'assignment_submission', 'assignment_brief', 'explanation', 'set_media'))
  NOT VALID;

ALTER TABLE question_sets ADD COLUMN last_viewed_at TIMESTAMPTZ NOT NULL DEFAULT now();
ALTER TABLE question_sets ADD COLUMN clear_notified_at TIMESTAMPTZ;
