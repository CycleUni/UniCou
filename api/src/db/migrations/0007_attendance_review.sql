-- Check-in review signals: the app may report that the OS flagged the location as mocked (stored only as a flag).
-- Staff see a record as "needs review" when its location was out of range / low accuracy / mocked, or when several
-- students checked in from one device on the same sheet (derived at read time from device_id).
ALTER TABLE attendance_records ADD COLUMN mock_location SMALLINT CHECK (mock_location IS NULL OR mock_location IN (0, 1));
CREATE INDEX ix_ar_device ON attendance_records (attendance_id, device_id) WHERE device_id IS NOT NULL;
