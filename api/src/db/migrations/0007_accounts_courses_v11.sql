-- UniCou migration 0007 — v1.1 accounts and course settings (M5-B01, M5-B02).
-- The v1.1 columns themselves (users.locale / notify_prefs_json, courses.visible_to_students /
-- student_history_enabled, close_reason 'course_deleted') already shipped in 0001–0003 (SDD §8.1:
-- defined early to avoid breaking changes). This migration only adds the indexes the new queries need.

-- T-AUTH-02: list / look up a course's TAs (and staff in general) without scanning the roster.
CREATE INDEX IF NOT EXISTS ix_cm_course_role ON course_members (course_id, course_role, status);

-- T-CRS-05: the live sweeper finds deleted courses that still have live units (teardown retry).
CREATE INDEX IF NOT EXISTS ix_courses_deleted ON courses (deleted_at) WHERE deleted_at IS NOT NULL;

