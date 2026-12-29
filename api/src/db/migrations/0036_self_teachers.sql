-- Teachers who made themselves one and are not proven yet (SDD §22.108): a row goes as soon as the school, a reviewer or an admin
-- confirms the person, or they have a course of their own; what is left goes back to student (jobs/selfTeacherExpiry.ts).
-- A table and not a column of `users`: the roster import inserts `users` rows by column position. Milliseconds, like the `users` and
-- `teacher_applications` times they come from and are compared with.
-- Expand only: a new table, which the previous release neither reads nor writes.
CREATE TABLE self_teachers (
  user_id     TEXT PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
  since       BIGINT NOT NULL,
  notified_at BIGINT
);

-- Who is one today: a teacher whose latest application was approved by their own claim. No notice yet, so nobody goes back without one.
-- Until now a later confirmation left no trace in the applications, so it is read from where it did. In doubt a person is left out:
-- a missing row only means that they stay a teacher.
INSERT INTO self_teachers (user_id, since)
SELECT u.id, COALESCE(a.reviewed_at, a.updated_at)
  FROM users u
  JOIN LATERAL (SELECT t.status, t.closed_via, t.reviewed_at, t.updated_at FROM teacher_applications t
                 WHERE t.user_id = u.id ORDER BY t.created_at DESC, t.id DESC LIMIT 1) a ON TRUE
 WHERE u.role = 'teacher' AND u.deleted_at IS NULL AND a.status = 'approved' AND a.closed_via = 'self'
   -- A school's sign-in called them something other than a student, and no admin has said that they are no teacher.
   AND NOT EXISTS (SELECT 1 FROM user_school_identities i
                    WHERE i.user_id = u.id AND i.auto_teacher_blocked_at IS NULL AND btrim(i.affiliation) <> ''
                      AND i.affiliation !~* '(^|[;,|])[[:space:]]*(student|學生)[[:space:]]*($|[@;,|])')
   -- An admin has set the role since.
   AND NOT EXISTS (SELECT 1 FROM audit_events e
                    WHERE e.action = 'admin.user_update' AND e.target_type = 'user' AND e.target_id = u.id
                      AND e.created_at >= COALESCE(a.reviewed_at, a.updated_at) AND e.details_json LIKE '%"role":"teacher"%')
   -- The address is on a staff domain of a school that approves by it (services/schools/staffRules.ts staffEmailApproves).
   AND NOT EXISTS (SELECT 1 FROM schools c
                    WHERE c.auto_approve_staff_domain = 1
                      AND lower(split_part(u.email, '@', 2)) <> COALESCE(c.uniauth_student_domain, '')
                      AND strpos(COALESCE(c.uniauth_domains_json, ''), '"' || lower(split_part(u.email, '@', 2)) || '"') > 0);
