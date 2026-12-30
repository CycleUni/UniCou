SET LOCAL lock_timeout = '5s';
-- The number a student joined by code with and did not get, because somebody in the course held it (SDD 22.69): staff see it on the
-- roster and settle it. It says something only while student_no is NULL. NULL in every row that is there already, and in those the
-- previous Worker writes. NOT VALID as in 0039: there is nothing to check.
ALTER TABLE course_members
  ADD COLUMN student_no_taken TEXT,
  ADD CONSTRAINT course_members_student_no_taken_check CHECK (length(student_no_taken) <= 20) NOT VALID;
-- The retention cleanup finds these rows too, as ix_cm_removed_no does for student_no. Empty for now.
CREATE INDEX ix_cm_removed_no_taken ON course_members (removed_at) WHERE status = 'removed' AND student_no_taken IS NOT NULL;
