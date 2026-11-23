-- UniCou migration 0018 — per-sheet "show on students' Home page" switch (SDD §8.3, §22.10).
-- 1 (default) = an open sheet appears in students' GET /me/home live[]; 0 = students only see it inside the course.
-- Sheets expanded from a schedule inherit the schedule's value. Attendance never sends push (D-18).

ALTER TABLE attendance_sessions ADD COLUMN show_on_home INTEGER NOT NULL DEFAULT 1 CHECK (show_on_home IN (0, 1));
ALTER TABLE attendance_schedules ADD COLUMN show_on_home INTEGER NOT NULL DEFAULT 1 CHECK (show_on_home IN (0, 1));
