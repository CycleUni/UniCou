-- The teacher's last choice of "show on students' Home" for attendance (SDD §22.10). Every new sheet or schedule
-- that does not say otherwise starts from it, in every course of that teacher; changing the switch anywhere updates it.
ALTER TABLE users ADD COLUMN attendance_show_on_home INTEGER NOT NULL DEFAULT 1 CHECK (attendance_show_on_home IN (0, 1));
