SET LOCAL lock_timeout = '5s';
-- The foreign keys that deleting a file or an account checks; without these each deleted row reads the whole table.
CREATE INDEX ix_as_user ON assignment_submissions (user_id);
CREATE INDEX ix_as_graded_by ON assignment_submissions (graded_by) WHERE graded_by IS NOT NULL;
CREATE INDEX ix_as_file ON assignment_submissions (file_id);
