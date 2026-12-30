SET LOCAL lock_timeout = '5s';
-- Where a member's student number came from (SDD 22.69): 1 = a file, the school sync or staff gave it, 0 = the student typed it,
-- NULL = no number, or not known (rows from before this column, and those the previous Worker writes): joined_via decides then.
-- NOT VALID: every row is NULL here, so there is nothing to check, and the table is not read under the lock.
ALTER TABLE course_members
  ADD COLUMN student_no_from_roster BIGINT,
  ADD CONSTRAINT course_members_student_no_from_roster_check CHECK (student_no_from_roster IN (0, 1)) NOT VALID;
