-- UniCou migration 0009 — attendance v1.1 (T-ATT-08 coordinate retention, T-ATT-09 scheduled GPS sheets).

-- GPS schedules open unattended (cron), so the classroom centre is fixed when the schedule is created
-- and copied onto every expanded sheet (SDD §10.12 deviation: no teacher device at open time).
ALTER TABLE attendance_schedules ADD COLUMN center_lat REAL;
ALTER TABLE attendance_schedules ADD COLUMN center_lng REAL;
ALTER TABLE attendance_schedules ADD COLUMN center_accuracy_m REAL;

-- ATT_GPS_RETENTION_DAYS: set once the sheet's coordinates (records and centre) have been purged.
ALTER TABLE attendance_sessions ADD COLUMN coords_purged_at INTEGER;
CREATE INDEX ix_att_coords_pending ON attendance_sessions (course_id) WHERE status = 'closed' AND coords_purged_at IS NULL;
CREATE INDEX ix_att_schedule ON attendance_sessions (schedule_id, status) WHERE schedule_id IS NOT NULL;
