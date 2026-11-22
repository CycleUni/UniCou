-- UniCou migration 0013 — group answering (SDD §8.3 activity_group_snapshots, D-14; T-QST-09, S-LIVE-08).
-- Columns for group / image answers and item images (answer_mode, require_image, media_file_id) exist since
-- 0003; this adds the lookup by group used to list a run's groups and to credit a group answer to every
-- snapshotted member in course statistics.

CREATE INDEX ix_ags_group ON activity_group_snapshots (activity_id, run_no, group_id);
