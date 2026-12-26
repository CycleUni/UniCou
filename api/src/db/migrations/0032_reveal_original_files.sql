SET LOCAL lock_timeout = '5s';
-- Every file of the submission a feedback-first response was about (SDD §22.61), so that a resubmission keeps them all;
-- original_file_id stays the first one. TEXT like assignment_submissions.file_ids_json, which it is a copy of.
-- Expand only: a nullable column. NULL (a response the previous release recorded, or one not answered yet) = original_file_id alone.
ALTER TABLE assignment_reveal_replies ADD COLUMN original_file_ids_json TEXT;
-- Responses whose submission has not been replaced since. '[]' is the single-file form (0004), which NULL says already.
UPDATE assignment_reveal_replies r SET original_file_ids_json = s.file_ids_json
  FROM assignment_submissions s
 WHERE s.assignment_id = r.assignment_id AND s.user_id = r.user_id AND s.file_id = r.original_file_id AND s.file_ids_json <> '[]';
