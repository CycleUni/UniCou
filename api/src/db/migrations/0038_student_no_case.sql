SET LOCAL lock_timeout = '5s';
-- One student number in two letter cases (b1, B1) is one number (SDD 22.69): the unique index ignores case from here on.
-- No write between the two statements below, or a pair made in between would fail the index.
LOCK TABLE course_members IN SHARE ROW EXCLUSIVE MODE;
-- Pairs that are there already: in conflict, which the index skips, for staff to settle. No number is changed.
UPDATE course_members m SET student_no_state = 'conflict'
 WHERE m.status = 'active' AND m.student_no IS NOT NULL AND m.student_no_state IS DISTINCT FROM 'conflict'
   AND EXISTS (SELECT 1 FROM course_members x
                WHERE x.course_id = m.course_id AND x.user_id <> m.user_id AND x.status = 'active'
                  AND UPPER(x.student_no) = UPPER(m.student_no));
DROP INDEX ux_cm_course_student_no;
CREATE UNIQUE INDEX ux_cm_course_student_no ON course_members (course_id, UPPER(student_no))
  WHERE status = 'active' AND student_no IS NOT NULL AND student_no_state IS DISTINCT FROM 'conflict';
