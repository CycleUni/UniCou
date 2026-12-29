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
INSERT INTO self_teachers (user_id, since)
SELECT u.id, COALESCE(a.reviewed_at, a.updated_at)
  FROM users u
  JOIN LATERAL (SELECT t.status, t.closed_via, t.reviewed_at, t.updated_at FROM teacher_applications t
                 WHERE t.user_id = u.id ORDER BY t.created_at DESC, t.id DESC LIMIT 1) a ON TRUE
 WHERE u.role = 'teacher' AND u.deleted_at IS NULL AND a.status = 'approved' AND a.closed_via = 'self';
