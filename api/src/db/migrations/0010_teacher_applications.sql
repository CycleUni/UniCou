-- Teacher applications (A-07 restored, SDD §22.33). A student asks to become a teacher (right after the first sign-in,
-- or later in settings); the admins of the school the application names review it, or the platform admins when it
-- names none (school_id NULL — also after that school is deleted). Trusted sources — a school sign-in that calls the
-- person staff, the school's roster sync, an admin setting the role — make the account a teacher directly and close its
-- pending application. No users column changes here, so no existing teacher is touched.
--   status      pending → approved | rejected | withdrawn; at most one pending row per user (ux_teacher_apps_pending).
--   closed_via  who closed it: self (withdrawn by the applicant), admin (reviewed, or the role set by an admin),
--               sso, roster, merge (account merge), ban (banned / deactivated), delete (account deleted).
CREATE TABLE teacher_applications (
  id            TEXT PRIMARY KEY,
  user_id       TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  school_id     TEXT REFERENCES schools (id),
  unit_title    TEXT NOT NULL CHECK (length(unit_title) BETWEEN 1 AND 100),
  note          TEXT CHECK (note IS NULL OR length(note) <= 500),
  status        TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'withdrawn')),
  reject_reason TEXT CHECK (reject_reason IS NULL OR length(reject_reason) BETWEEN 1 AND 500),
  reviewed_by   TEXT REFERENCES users (id),
  reviewed_at   INTEGER,
  closed_via    TEXT CHECK (closed_via IS NULL OR closed_via IN ('self', 'admin', 'sso', 'roster', 'merge', 'ban', 'delete')),
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  CHECK ((status = 'pending') = (closed_via IS NULL)),
  CHECK ((status = 'rejected') = (reject_reason IS NOT NULL))
);
CREATE UNIQUE INDEX ux_teacher_apps_pending ON teacher_applications (user_id) WHERE status = 'pending';
CREATE INDEX ix_teacher_apps_user ON teacher_applications (user_id, created_at);
CREATE INDEX ix_teacher_apps_status ON teacher_applications (status, school_id, created_at);
