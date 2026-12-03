-- Scheduled attendance is opt-in (SDD §22.17): the per-minute cron opens a schedule's sheets only while its
-- `auto_open` is 1. New schedules start off (the column default and the API default); schedules that already exist
-- were created when every schedule auto-opened, so they stay on and keep running as their teachers set them up.
ALTER TABLE attendance_schedules ADD COLUMN auto_open INTEGER NOT NULL DEFAULT 0 CHECK (auto_open IN (0, 1));
UPDATE attendance_schedules SET auto_open = 1 WHERE deleted_at IS NULL;
