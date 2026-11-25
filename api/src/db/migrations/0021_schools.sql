-- UniCou migration 0021 — schools (docs/04-admin.md §4.3).
-- A school owns one class-period table (NULL = inherit the platform default, platform_settings 'school.periods', then the
-- built-in table). Users pick a school themselves or stay unassigned (a future school SSO will bind it by domain); a course
-- uses the table of its owner's school. School admins (users.admin_scope = 'school') manage the school they belong to.
CREATE TABLE schools (
  id           TEXT PRIMARY KEY,
  name         TEXT NOT NULL,
  periods_json TEXT,
  created_at   INTEGER NOT NULL,
  updated_at   INTEGER NOT NULL,
  updated_by   TEXT
);
CREATE UNIQUE INDEX ux_schools_name ON schools (lower(name));

-- RESTRICT: a school with members cannot disappear under them (the service also checks, for a friendlier error).
ALTER TABLE users ADD COLUMN school_id TEXT REFERENCES schools (id) ON DELETE RESTRICT;
CREATE INDEX ix_users_school ON users (school_id);
