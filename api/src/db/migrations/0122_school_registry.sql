-- UniAuth school registry and teacher auto-approval (SDD §22.42). Additive only: safe to apply before the new Worker is
-- deployed; none of it is read with local accounts.
-- schools: the local row keeps its id and everything that is UniCou's own (class periods, roster source, rules below).
-- uniauth_* mirror the shared registry and are overwritten by every sync; NULL = a school only UniCou knows.
ALTER TABLE schools ADD COLUMN uniauth_id TEXT;
ALTER TABLE schools ADD COLUMN uniauth_domains_json TEXT;
ALTER TABLE schools ADD COLUMN uniauth_student_domain TEXT;
ALTER TABLE schools ADD COLUMN uniauth_active INTEGER;
-- Affiliation values (from the school's sign-in) that mean staff; NULL = the built-in list, '[]' = nobody.
ALTER TABLE schools ADD COLUMN staff_affiliations_json TEXT;
-- 1 = a confirmed address on a staff domain of this school is enough (only for a school whose students have their own domain).
ALTER TABLE schools ADD COLUMN auto_approve_staff_domain INTEGER NOT NULL DEFAULT 0;
CREATE UNIQUE INDEX ux_schools_uniauth ON schools (uniauth_id) WHERE uniauth_id IS NOT NULL;

-- What the school's sign-in last said about a person, and whether an admin has said "not a teacher" (then nothing makes
-- them one automatically again).
CREATE TABLE user_school_identities (
  user_id                 TEXT PRIMARY KEY NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  uniauth_school_id       TEXT,
  student_no              TEXT,
  affiliation             TEXT,
  verified_at             INTEGER,
  auto_teacher_blocked_at INTEGER
);

-- teacher_applications: the applicant's address was on the school's mailbox domain when they applied (shown to the
-- reviewer); auto_rule names the rule that approved it without one.
ALTER TABLE teacher_applications ADD COLUMN school_email INTEGER NOT NULL DEFAULT 0;
ALTER TABLE teacher_applications ADD COLUMN auto_rule TEXT CHECK (auto_rule IS NULL OR auto_rule = 'staff_email');

-- School sign-in through UniAuth, native app: the session starts at the hand-off, with the token version seen at the callback.
ALTER TABLE sso_handoffs ADD COLUMN auth_token_version INTEGER;
