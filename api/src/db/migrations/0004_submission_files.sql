-- Homework may carry several files (S-HW-01): the ids of all files of a submission, in order. '[]' is the single-file
-- form before this change, where file_id alone is the submission. file_id stays the first file, so older readers work.
ALTER TABLE assignment_submissions ADD COLUMN file_ids_json TEXT NOT NULL DEFAULT '[]';
