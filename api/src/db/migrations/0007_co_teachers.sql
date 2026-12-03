-- Co-teachers (SDD §22.14): a course may have several teachers (course_role 'owner'). `courses.owner_id` stays the
-- primary teacher — the one who may delete the course and remove other teachers. Only the one-owner index goes.
DROP INDEX IF EXISTS ux_cm_owner;
