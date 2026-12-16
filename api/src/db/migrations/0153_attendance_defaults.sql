-- Attendance: teachers' remembered sheet settings and the rotating code on schedules (SDD §10.11, §11.2). Additive
-- only: safe to apply before the new Worker is deployed.
-- The teacher's last explicit choice of on-time and late minutes, record-late and code-required, as canonical JSON
-- ({"code_required":…,"late_min":…,"on_time_min":…,"record_late":…}); NULL = never chose, the POLICY defaults apply.
ALTER TABLE users ADD COLUMN attendance_defaults_json TEXT;

-- Sheets expanded from a schedule inherit it, like record_late (they were always 0 before).
ALTER TABLE attendance_schedules ADD COLUMN code_required INTEGER NOT NULL DEFAULT 0 CHECK (code_required IN (0, 1));
