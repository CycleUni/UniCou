-- Indexes only (0027 to 0030): nothing the previous release does not work with. A file is one transaction, and each holds the locks of
-- one part of the schema only, so none can deadlock with somebody saving; one that has to wait too long fails and is run again.
SET LOCAL lock_timeout = '5s';
-- Every download link looks for the questions that show the file, by picture, by explanation and by option picture.
CREATE INDEX ix_items_media_file ON activity_items (media_file_id) WHERE media_file_id IS NOT NULL;
CREATE INDEX ix_items_explanation_file ON activity_items (explanation_file_id) WHERE explanation_file_id IS NOT NULL;
CREATE INDEX ix_opts_media_file ON item_options (media_file_id) WHERE media_file_id IS NOT NULL;
