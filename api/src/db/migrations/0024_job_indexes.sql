-- Indexes only: nothing the previous release does not work with.
-- Every download link looks for the questions that show the file, by picture, by explanation and by option picture.
CREATE INDEX ix_items_media_file ON activity_items (media_file_id) WHERE media_file_id IS NOT NULL;
CREATE INDEX ix_items_explanation_file ON activity_items (explanation_file_id) WHERE explanation_file_id IS NOT NULL;
CREATE INDEX ix_opts_media_file ON item_options (media_file_id) WHERE media_file_id IS NOT NULL;
-- The foreign keys that deleting a file or an account checks; without these each deleted row reads the whole table.
CREATE INDEX ix_as_user ON assignment_submissions (user_id);
CREATE INDEX ix_as_graded_by ON assignment_submissions (graded_by) WHERE graded_by IS NOT NULL;
CREATE INDEX ix_as_file ON assignment_submissions (file_id);
CREATE INDEX ix_emb_user ON exam_monitor_beats (user_id);
-- The next scheduled opening is also looked for among the activities that are ready.
DROP INDEX ix_act_scheduled;
CREATE INDEX ix_act_scheduled ON activities (scheduled_open_at)
  WHERE status IN ('scheduled', 'ready') AND scheduled_open_at IS NOT NULL;
