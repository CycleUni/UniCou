-- UniCou migration 0001 — accounts, courses, roster staging, folders, audit, queue dedupe (SDD §8.3).
-- Conventions (SDD §8.1): UUIDv7 TEXT ids, epoch-ms INTEGER times, 0/1 booleans with CHECK,
-- TEXT enums with CHECK, soft delete via deleted_at + partial unique indexes.

-- ── 帳號 ────────────────────────────────────────────────
CREATE TABLE users (
  id                 TEXT PRIMARY KEY NOT NULL,
  email              TEXT NOT NULL CHECK (email = lower(email) AND length(email) BETWEEN 3 AND 254),
  password_hash      TEXT,
  password_params    TEXT,
  display_name       TEXT NOT NULL CHECK (length(display_name) BETWEEN 1 AND 50),
  default_student_no TEXT CHECK (default_student_no IS NULL OR length(default_student_no) <= 20),
  role               TEXT NOT NULL DEFAULT 'student' CHECK (role IN ('student', 'ta', 'teacher', 'admin')),
  teacher_status     TEXT NOT NULL DEFAULT 'none' CHECK (teacher_status IN ('none', 'pending', 'approved')),
  is_active          INTEGER NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
  is_banned          INTEGER NOT NULL DEFAULT 0 CHECK (is_banned IN (0, 1)),
  token_version      INTEGER NOT NULL DEFAULT 0 CHECK (token_version >= 0),
  email_verified_at  INTEGER,
  activated_at       INTEGER,
  locale             TEXT NOT NULL DEFAULT 'zh-TW' CHECK (locale IN ('zh-TW', 'en')),
  notify_prefs_json  TEXT,
  created_at         INTEGER NOT NULL,
  updated_at         INTEGER NOT NULL,
  deleted_at         INTEGER
);
CREATE UNIQUE INDEX ux_users_email ON users (email) WHERE deleted_at IS NULL;
CREATE INDEX ix_users_role ON users (role, created_at);

CREATE TABLE refresh_tokens (
  jti          TEXT PRIMARY KEY NOT NULL,
  user_id      TEXT NOT NULL REFERENCES users (id),
  family_id    TEXT NOT NULL,
  client_kind  TEXT NOT NULL CHECK (client_kind IN ('web', 'native', 'web_bearer')),
  device_label TEXT CHECK (device_label IS NULL OR length(device_label) <= 60),
  issued_at    INTEGER NOT NULL,
  expires_at   INTEGER NOT NULL,
  rotated_at   INTEGER,
  replaced_by  TEXT,
  revoked_at   INTEGER
);
CREATE INDEX ix_rt_family ON refresh_tokens (family_id);
CREATE INDEX ix_rt_user ON refresh_tokens (user_id, revoked_at);
CREATE INDEX ix_rt_expiry ON refresh_tokens (expires_at);

CREATE TABLE one_time_tokens (
  id          TEXT PRIMARY KEY NOT NULL,
  user_id     TEXT NOT NULL REFERENCES users (id),
  purpose     TEXT NOT NULL CHECK (purpose IN ('activate', 'verify_email', 'reset_password')),
  token_hash  TEXT NOT NULL UNIQUE,
  expires_at  INTEGER NOT NULL,
  consumed_at INTEGER,
  created_at  INTEGER NOT NULL
);
CREATE INDEX ix_ott_user_purpose ON one_time_tokens (user_id, purpose, consumed_at);

-- ── 課程與名單 ──────────────────────────────────────────
CREATE TABLE courses (
  id                      TEXT PRIMARY KEY NOT NULL,
  owner_id                TEXT NOT NULL REFERENCES users (id),
  title                   TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 100),
  semester                TEXT CHECK (semester IS NULL OR length(semester) <= 20),
  description             TEXT CHECK (description IS NULL OR length(description) <= 2000),
  join_code               TEXT CHECK (join_code IS NULL OR (length(join_code) = 6 AND join_code NOT GLOB '*[^ABCDEFGHJKLMNPQRSTUVWXYZ23456789]*')),
  join_code_enabled       INTEGER NOT NULL DEFAULT 1 CHECK (join_code_enabled IN (0, 1)),
  visible_to_students     INTEGER NOT NULL DEFAULT 1 CHECK (visible_to_students IN (0, 1)),
  student_history_enabled INTEGER NOT NULL DEFAULT 1 CHECK (student_history_enabled IN (0, 1)),
  settings_json           TEXT,
  stats_rev               INTEGER NOT NULL DEFAULT 0 CHECK (stats_rev >= 0),
  rev                     INTEGER NOT NULL DEFAULT 0 CHECK (rev >= 0),
  created_at              INTEGER NOT NULL,
  updated_at              INTEGER NOT NULL,
  deleted_at              INTEGER
);
CREATE UNIQUE INDEX ux_courses_join_code ON courses (join_code) WHERE join_code IS NOT NULL AND deleted_at IS NULL;
CREATE INDEX ix_courses_owner ON courses (owner_id, created_at DESC);

CREATE TABLE course_members (
  course_id   TEXT NOT NULL REFERENCES courses (id),
  user_id     TEXT NOT NULL REFERENCES users (id),
  course_role TEXT NOT NULL CHECK (course_role IN ('owner', 'ta', 'student')),
  seat_no     INTEGER CHECK (seat_no IS NULL OR seat_no > 0),
  student_no  TEXT CHECK (student_no IS NULL OR length(student_no) <= 20),
  joined_via  TEXT NOT NULL CHECK (joined_via IN ('import', 'manual', 'join_code', 'owner', 'invite')),
  status      TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'removed')),
  created_at  INTEGER NOT NULL,
  removed_at  INTEGER,
  PRIMARY KEY (course_id, user_id),
  CHECK (course_role = 'student' OR seat_no IS NULL),
  CHECK ((status = 'removed') = (removed_at IS NOT NULL))
);
CREATE INDEX ix_cm_user ON course_members (user_id, status);
CREATE INDEX ix_cm_course_seat ON course_members (course_id, status, seat_no);
CREATE UNIQUE INDEX ux_cm_course_seat ON course_members (course_id, seat_no) WHERE status = 'active' AND seat_no IS NOT NULL;
CREATE UNIQUE INDEX ux_cm_course_student_no ON course_members (course_id, student_no) WHERE status = 'active' AND student_no IS NOT NULL;
CREATE UNIQUE INDEX ux_cm_owner ON course_members (course_id) WHERE course_role = 'owner';

CREATE TABLE roster_imports (
  id           TEXT PRIMARY KEY NOT NULL,
  course_id    TEXT NOT NULL REFERENCES courses (id),
  created_by   TEXT NOT NULL REFERENCES users (id),
  rows_json    TEXT NOT NULL,
  summary_json TEXT NOT NULL,
  status       TEXT NOT NULL DEFAULT 'preview' CHECK (status IN ('preview', 'committed', 'expired')),
  expires_at   INTEGER NOT NULL,
  created_at   INTEGER NOT NULL
);
CREATE INDEX ix_ri_course ON roster_imports (course_id, created_at DESC);
CREATE INDEX ix_ri_expiry ON roster_imports (status, expires_at);

-- ── 題目（資料夾）─────────────────────────────────────────
CREATE TABLE folders (
  id         TEXT PRIMARY KEY NOT NULL,
  course_id  TEXT NOT NULL REFERENCES courses (id),
  name       TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 50),
  sort       INTEGER NOT NULL DEFAULT 0,
  auto_date  TEXT CHECK (auto_date IS NULL OR auto_date GLOB '[0-9][0-9][0-9][0-9]-[0-1][0-9]-[0-3][0-9]'),
  created_at INTEGER NOT NULL,
  deleted_at INTEGER
);
CREATE INDEX ix_folders_course ON folders (course_id, sort);
CREATE UNIQUE INDEX ux_folders_auto_date ON folders (course_id, auto_date) WHERE auto_date IS NOT NULL AND deleted_at IS NULL;

-- ── 稽核與佇列 ──────────────────────────────────────────
CREATE TABLE audit_events (
  id           TEXT PRIMARY KEY NOT NULL,
  actor_id     TEXT,
  course_id    TEXT,
  action       TEXT NOT NULL,
  target_type  TEXT,
  target_id    TEXT,
  details_json TEXT,
  ip           TEXT,
  ua           TEXT CHECK (ua IS NULL OR length(ua) <= 200),
  request_id   TEXT,
  created_at   INTEGER NOT NULL
);
CREATE INDEX ix_audit_course ON audit_events (course_id, created_at DESC);
CREATE INDEX ix_audit_actor ON audit_events (actor_id, created_at DESC);
CREATE INDEX ix_audit_created ON audit_events (created_at);

CREATE TABLE queue_dedupe (
  key        TEXT PRIMARY KEY NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE INDEX ix_qd_created ON queue_dedupe (created_at);
