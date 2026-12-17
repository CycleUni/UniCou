-- Student-number trust (SDD §22.69). A number the student typed when joining with the code is a CLAIM until the roster
-- matches it or staff confirm it; a roster import that lists a number someone else claimed marks both rows 'conflict' for
-- staff to settle. Numbers staff enter (import, manual add) are 'confirmed'. NULL = no number.
ALTER TABLE course_members ADD COLUMN student_no_state TEXT
  CHECK (student_no_state IS NULL OR student_no_state IN ('claimed', 'confirmed', 'conflict'));

-- A number in conflict is held by two (or more) active members until staff pick one, so the unique rule skips those rows.
DROP INDEX ux_cm_course_student_no;
CREATE UNIQUE INDEX ux_cm_course_student_no ON course_members (course_id, student_no)
  WHERE status = 'active' AND student_no IS NOT NULL AND student_no_state IS NOT 'conflict';

-- The retention sweep (jobs/cleanup.ts): removed members whose number is still stored.
CREATE INDEX ix_cm_removed_no ON course_members (removed_at) WHERE status = 'removed' AND student_no IS NOT NULL;
