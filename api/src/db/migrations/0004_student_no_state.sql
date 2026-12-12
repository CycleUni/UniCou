-- Student-number trust state (docs/05-school-verification.md Q15, §14/§16). A number a student typed themselves is only a CLAIM
-- until the roster matches it or staff confirm it; a teacher import that wants a number a student already claimed marks both
-- rows 'conflict' for staff to resolve. NULL = no number, or a row from before this migration whose number cannot be judged.
-- 'verified' and 'mismatch' are reserved for a future UniAuth-verified number (docs/05 §16.2); nothing writes them yet. They are in the
-- CHECK now because changing a CHECK later means rebuilding the table.
ALTER TABLE course_members ADD COLUMN student_no_state TEXT
  CHECK (student_no_state IS NULL OR student_no_state IN ('claimed', 'confirmed', 'conflict', 'verified', 'mismatch'));

-- Existing numbers: typed at joining with the join code = claimed; roster import, manual add, school sync = confirmed.
UPDATE course_members SET student_no_state = CASE WHEN joined_via = 'join_code' THEN 'claimed' ELSE 'confirmed' END
 WHERE student_no IS NOT NULL;

-- A number in conflict is held by two (or more) active members until staff pick one, so the unique rule skips those rows.
DROP INDEX ux_cm_course_student_no;
CREATE UNIQUE INDEX ux_cm_course_student_no ON course_members (course_id, student_no)
  WHERE status = 'active' AND student_no IS NOT NULL AND student_no_state IS NOT 'conflict';

-- The retention sweep (cleanup.ts): removed members whose number is still stored.
CREATE INDEX ix_cm_removed_no ON course_members (removed_at) WHERE status = 'removed' AND student_no IS NOT NULL;
