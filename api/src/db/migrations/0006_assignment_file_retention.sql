-- An expired file keeps its row (a submission still points at it) with status 'expired'; its stored object is deleted.
ALTER TABLE files DROP CONSTRAINT files_status_check;
ALTER TABLE files ADD CONSTRAINT files_status_check CHECK (status IN ('pending', 'committed', 'orphaned', 'expired'));

-- Submitted homework files are kept for a limited time (SDD §12.6): one year after the assignment's due date (its
-- creation when it has none), unless staff keep them longer (at most two years in all). Only the files go; grades,
-- feedback and the submission rows stay. A row exists only once something happened for the assignment: staff kept the
-- files longer (keep_until), the 30-day notice went out (notified_at) or the files were removed (expired_at).
CREATE TABLE assignment_file_retention (
  assignment_id TEXT PRIMARY KEY,
  keep_until BIGINT,
  notified_at BIGINT,
  expired_at BIGINT
);
