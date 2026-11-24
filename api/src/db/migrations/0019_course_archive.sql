-- UniCou migration 0019 — course archive (封存課程; SDD §8.3, §22.11).
-- NULL = active. An archived course leaves the default "my courses" list, GET /me/home and the week timetable,
-- and becomes read-only: joining, attendance, activities going live, assignments, announcements and draws are
-- refused with 409 courses.errArchived. Owner-only POST /courses/{cid}/archive | /unarchive set / clear it.

ALTER TABLE courses ADD COLUMN archived_at INTEGER;
