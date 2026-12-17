-- UniCou on Postgres (Neon, reached through Hyperdrive): the whole schema in one migration, the final state of the 44 D1 migrations
-- (nothing was deployed on D1 with data worth keeping). Times are epoch milliseconds and every INTEGER of SQLite is a BIGINT (read back as
-- a JS number); 0/1 flags stay BIGINT with their CHECK. Hand-maintained: src/db/schema.ts mirrors it and test/db/schema.test.ts fails
-- when the two drift.

CREATE TABLE schools (
  id           TEXT PRIMARY KEY,
  name         TEXT NOT NULL,
  periods_json TEXT,
  created_at   BIGINT NOT NULL,
  updated_at   BIGINT NOT NULL,
  updated_by   TEXT
, uniauth_id TEXT, uniauth_domains_json TEXT, uniauth_student_domain TEXT, uniauth_active BIGINT, staff_affiliations_json TEXT, auto_approve_staff_domain BIGINT NOT NULL DEFAULT 0, term_region TEXT);

CREATE TABLE users (
  id                 TEXT PRIMARY KEY NOT NULL,
  email              TEXT NOT NULL CHECK (email = lower(email) AND length(email) BETWEEN 3 AND 254),
  password_hash      TEXT,
  password_params    TEXT,
  display_name       TEXT NOT NULL CHECK (length(display_name) BETWEEN 1 AND 50),
  default_student_no TEXT CHECK (default_student_no IS NULL OR length(default_student_no) <= 20),
  role               TEXT NOT NULL DEFAULT 'student' CHECK (role IN ('student', 'ta', 'teacher', 'admin')),
  is_active          BIGINT NOT NULL DEFAULT 1 CHECK (is_active IN (0, 1)),
  is_banned          BIGINT NOT NULL DEFAULT 0 CHECK (is_banned IN (0, 1)),
  token_version      BIGINT NOT NULL DEFAULT 0 CHECK (token_version >= 0),
  email_verified_at  BIGINT,
  activated_at       BIGINT,
  locale             TEXT NOT NULL DEFAULT 'zh-TW' CHECK (locale IN ('zh-TW', 'en')),
  notify_prefs_json  TEXT,
  created_at         BIGINT NOT NULL,
  updated_at         BIGINT NOT NULL,
  deleted_at         BIGINT,
  periods_json TEXT,
  admin_scope TEXT NOT NULL DEFAULT 'platform' CHECK (admin_scope IN ('platform', 'school')),
  school_id TEXT REFERENCES schools (id) ON DELETE RESTRICT,
  attendance_show_on_home BIGINT NOT NULL DEFAULT 1 CHECK (attendance_show_on_home IN (0, 1)),
  invite_expires_at BIGINT,
  username TEXT CHECK (username IS NULL OR (length(username) BETWEEN 3 AND 20 AND username = lower(username))),
  timetable_visibility TEXT NOT NULL DEFAULT 'private' CHECK (timetable_visibility IN ('private', 'friends', 'public')),
  friend_requests_open BIGINT NOT NULL DEFAULT 1 CHECK (friend_requests_open IN (0, 1))
, term_region TEXT, home_live_until BIGINT, attendance_defaults_json TEXT);

CREATE TABLE refresh_tokens (
  jti          TEXT PRIMARY KEY NOT NULL,
  user_id      TEXT NOT NULL REFERENCES users (id),
  family_id    TEXT NOT NULL,
  client_kind  TEXT NOT NULL CHECK (client_kind IN ('web', 'native', 'web_bearer')),
  device_label TEXT CHECK (device_label IS NULL OR length(device_label) <= 60),
  issued_at    BIGINT NOT NULL,
  expires_at   BIGINT NOT NULL,
  rotated_at   BIGINT,
  replaced_by  TEXT,
  revoked_at   BIGINT
, auth_token_version BIGINT, auth_checked_at BIGINT, exam_activity_id TEXT);

CREATE TABLE one_time_tokens (
  id          TEXT PRIMARY KEY NOT NULL,
  user_id     TEXT NOT NULL REFERENCES users (id),
  purpose     TEXT NOT NULL CHECK (purpose IN ('activate', 'verify_email', 'reset_password')),
  token_hash  TEXT NOT NULL UNIQUE,
  expires_at  BIGINT NOT NULL,
  consumed_at BIGINT,
  created_at  BIGINT NOT NULL
);

CREATE TABLE courses (
  id                      TEXT PRIMARY KEY NOT NULL,
  owner_id                TEXT NOT NULL REFERENCES users (id),
  title                   TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 100),
  semester                TEXT CHECK (semester IS NULL OR length(semester) <= 20),
  description             TEXT CHECK (description IS NULL OR length(description) <= 2000),
  join_code               TEXT CHECK (join_code IS NULL OR (length(join_code) = 6 AND join_code ~ '^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]*$')),
  join_code_enabled       BIGINT NOT NULL DEFAULT 1 CHECK (join_code_enabled IN (0, 1)),
  visible_to_students     BIGINT NOT NULL DEFAULT 1 CHECK (visible_to_students IN (0, 1)),
  student_history_enabled BIGINT NOT NULL DEFAULT 1 CHECK (student_history_enabled IN (0, 1)),
  settings_json           TEXT,
  stats_rev               BIGINT NOT NULL DEFAULT 0 CHECK (stats_rev >= 0),
  rev                     BIGINT NOT NULL DEFAULT 0 CHECK (rev >= 0),
  created_at              BIGINT NOT NULL,
  updated_at              BIGINT NOT NULL,
  deleted_at              BIGINT,
  periods_json TEXT,
  archived_at BIGINT,
  department TEXT,
  school_id TEXT REFERENCES schools(id),
  external_key TEXT CHECK (external_key IS NULL OR length(external_key) BETWEEN 1 AND 120)
, messages_open BIGINT NOT NULL DEFAULT 0 CHECK (messages_open IN (0, 1)), owner_deleted_at BIGINT, is_sample BIGINT NOT NULL DEFAULT 0 CHECK (is_sample IN (0, 1)), term_region TEXT, term_starts_at BIGINT, term_ends_at BIGINT, auto_archive BIGINT NOT NULL DEFAULT 1);

CREATE TABLE course_members (
  course_id   TEXT NOT NULL REFERENCES courses (id),
  user_id     TEXT NOT NULL REFERENCES users (id),
  course_role TEXT NOT NULL CHECK (course_role IN ('owner', 'ta', 'student')),
  seat_no     BIGINT CHECK (seat_no IS NULL OR seat_no > 0),
  student_no  TEXT CHECK (student_no IS NULL OR length(student_no) <= 20),
  joined_via  TEXT NOT NULL CHECK (joined_via IN ('import', 'manual', 'join_code', 'owner', 'invite')),
  status      TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'removed')),
  created_at  BIGINT NOT NULL,
  removed_at  BIGINT, auditing BIGINT NOT NULL DEFAULT 0 CHECK (auditing IN (0, 1)), student_no_state TEXT
  CHECK (student_no_state IS NULL OR student_no_state IN ('claimed', 'confirmed', 'conflict')),
  PRIMARY KEY (course_id, user_id),
  CHECK (course_role = 'student' OR seat_no IS NULL),
  CHECK ((status = 'removed') = (removed_at IS NOT NULL))
);

CREATE TABLE roster_imports (
  id           TEXT PRIMARY KEY NOT NULL,
  course_id    TEXT NOT NULL REFERENCES courses (id),
  created_by   TEXT NOT NULL REFERENCES users (id),
  rows_json    TEXT NOT NULL,
  summary_json TEXT NOT NULL,
  status       TEXT NOT NULL DEFAULT 'preview' CHECK (status IN ('preview', 'committed', 'expired')),
  expires_at   BIGINT NOT NULL,
  created_at   BIGINT NOT NULL
);

CREATE TABLE folders (
  id         TEXT PRIMARY KEY NOT NULL,
  course_id  TEXT NOT NULL REFERENCES courses (id),
  name       TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 50),
  sort       BIGINT NOT NULL DEFAULT 0,
  auto_date  TEXT CHECK (auto_date IS NULL OR auto_date ~ '^[0-9]{4}-[0-1][0-9]-[0-3][0-9]$'),
  created_at BIGINT NOT NULL,
  deleted_at BIGINT
);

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
  created_at   BIGINT NOT NULL
);

CREATE TABLE queue_dedupe (
  key        TEXT PRIMARY KEY NOT NULL,
  created_at BIGINT NOT NULL
);

CREATE TABLE class_sessions (
  id         TEXT PRIMARY KEY NOT NULL,
  course_id  TEXT NOT NULL REFERENCES courses (id),
  date       TEXT NOT NULL CHECK (date ~ '^[0-9]{4}-[0-1][0-9]-[0-3][0-9]$'),
  started_at BIGINT NOT NULL,
  ended_at   BIGINT
);

CREATE TABLE attendance_schedules (
  id          TEXT PRIMARY KEY NOT NULL,
  course_id   TEXT NOT NULL REFERENCES courses (id),
  mode        TEXT NOT NULL CHECK (mode IN ('quick', 'gps')),
  start_date  TEXT NOT NULL,
  end_date    TEXT NOT NULL,
  weekdays    BIGINT NOT NULL CHECK (weekdays BETWEEN 1 AND 127),
  time_of_day TEXT NOT NULL CHECK (time_of_day ~ '^[0-2][0-9]:[0-5][0-9]$'),
  timezone    TEXT NOT NULL DEFAULT 'Asia/Taipei',
  on_time_min BIGINT NOT NULL,
  late_min    BIGINT NOT NULL,
  record_late BIGINT NOT NULL DEFAULT 1 CHECK (record_late IN (0, 1)),
  radius_m    BIGINT NOT NULL DEFAULT 100 CHECK (radius_m BETWEEN 10 AND 5000),
  created_by  TEXT NOT NULL REFERENCES users (id),
  created_at  BIGINT NOT NULL,
  deleted_at  BIGINT,
  center_lat DOUBLE PRECISION,
  center_lng DOUBLE PRECISION,
  center_accuracy_m DOUBLE PRECISION,
  show_on_home BIGINT NOT NULL DEFAULT 1 CHECK (show_on_home IN (0, 1)),
  auto_open BIGINT NOT NULL DEFAULT 0 CHECK (auto_open IN (0, 1))
, code_required BIGINT NOT NULL DEFAULT 0 CHECK (code_required IN (0, 1)));

CREATE TABLE attendance_sessions (
  id                TEXT PRIMARY KEY NOT NULL,
  course_id         TEXT NOT NULL REFERENCES courses (id),
  class_session_id  TEXT REFERENCES class_sessions (id),
  title             TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 100),
  mode              TEXT NOT NULL CHECK (mode IN ('manual', 'quick', 'gps')),
  -- `open` and later are written only by the CourseLive DO (status outbox / verify statement).
  status            TEXT NOT NULL CHECK (status IN ('scheduled', 'open', 'closing', 'flushing', 'flush_failed', 'closed', 'cancelled')),
  on_time_min       BIGINT NOT NULL CHECK (on_time_min BETWEEN 0 AND 180),
  late_min          BIGINT NOT NULL CHECK (late_min BETWEEN 0 AND 180),
  record_late       BIGINT NOT NULL DEFAULT 1 CHECK (record_late IN (0, 1)),
  code_required     BIGINT NOT NULL DEFAULT 0 CHECK (code_required IN (0, 1)),
  center_lat        DOUBLE PRECISION,
  center_lng        DOUBLE PRECISION,
  center_accuracy_m DOUBLE PRECISION,
  radius_m          BIGINT NOT NULL DEFAULT 100 CHECK (radius_m BETWEEN 10 AND 5000),
  scheduled_open_at BIGINT,
  opened_at         BIGINT,
  closes_at         BIGINT,
  closed_at         BIGINT,
  close_reason      TEXT CHECK (close_reason IS NULL OR close_reason IN ('manual', 'timer', 'hard_cap', 'course_deleted')),
  status_changed_at BIGINT NOT NULL,
  flushed_at        BIGINT,
  record_count      BIGINT NOT NULL DEFAULT 0,
  schedule_id       TEXT REFERENCES attendance_schedules (id),
  rev               BIGINT NOT NULL DEFAULT 0,
  created_by        TEXT NOT NULL REFERENCES users (id),
  created_at        BIGINT NOT NULL,
  deleted_at        BIGINT, coords_purged_at BIGINT, show_on_home BIGINT NOT NULL DEFAULT 1 CHECK (show_on_home IN (0, 1)),
  CHECK (status <> 'closed' OR flushed_at IS NOT NULL),
  CHECK (on_time_min + late_min BETWEEN 1 AND 180)
);

CREATE TABLE attendance_records (
  attendance_id TEXT NOT NULL REFERENCES attendance_sessions (id),
  user_id       TEXT NOT NULL REFERENCES users (id),
  status        TEXT NOT NULL CHECK (status IN ('on_time', 'late', 'absent', 'leave')),
  leave_type    TEXT CHECK (leave_type IS NULL OR length(leave_type) <= 30),
  checked_in_at BIGINT,
  source        TEXT NOT NULL DEFAULT 'system' CHECK (source IN ('self', 'staff', 'system')),
  lat           DOUBLE PRECISION,
  lng           DOUBLE PRECISION,
  accuracy_m    DOUBLE PRECISION,
  distance_m    DOUBLE PRECISION,
  gps_flag      TEXT NOT NULL DEFAULT 'none' CHECK (gps_flag IN ('none', 'out_of_range', 'low_accuracy', 'confirmed')),
  device_id     TEXT CHECK (device_id IS NULL OR length(device_id) <= 64),
  updated_by    TEXT,
  updated_at    BIGINT NOT NULL,
  rev           BIGINT NOT NULL DEFAULT 0 CHECK (rev >= 0),
  PRIMARY KEY (attendance_id, user_id),
  CHECK (status = 'leave' OR leave_type IS NULL)
);

CREATE TABLE activities (
  id                 TEXT PRIMARY KEY NOT NULL,
  course_id          TEXT NOT NULL REFERENCES courses (id),
  folder_id          TEXT REFERENCES folders (id),
  kind               TEXT NOT NULL CHECK (kind IN ('question', 'quick', 'set', 'exam', 'peer')),
  title              TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  -- `open` and later are written only by the CourseLive DO; `closed` only by its verify statement.
  status             TEXT NOT NULL CHECK (status IN ('draft', 'ready', 'scheduled', 'open', 'closing', 'flushing', 'flush_failed', 'closed')),
  answer_mode        TEXT NOT NULL DEFAULT 'individual' CHECK (answer_mode IN ('individual', 'group')),
  anonymous          BIGINT NOT NULL DEFAULT 0 CHECK (anonymous IN (0, 1)),
  allow_revise       BIGINT NOT NULL DEFAULT 0 CHECK (allow_revise IN (0, 1)),
  revealed           BIGINT NOT NULL DEFAULT 0 CHECK (revealed IN (0, 1)),
  show_names         BIGINT NOT NULL DEFAULT 0 CHECK (show_names IN (0, 1)),
  duration_sec       BIGINT CHECK (duration_sec IS NULL OR duration_sec BETWEEN 1 AND 10800),
  scheduled_open_at  BIGINT,
  scheduled_close_at BIGINT,
  opened_at          BIGINT,
  ends_at            BIGINT,
  closed_at          BIGINT,
  hard_close_at      BIGINT,
  close_reason       TEXT CHECK (close_reason IS NULL OR close_reason IN ('manual', 'timer', 'hard_cap', 'session_end', 'course_deleted')),
  status_changed_at  BIGINT NOT NULL,
  flushed_at         BIGINT,
  response_count     BIGINT,
  submission_count   BIGINT,
  class_session_id   TEXT REFERENCES class_sessions (id),
  run_no             BIGINT NOT NULL DEFAULT 1 CHECK (run_no >= 1),
  settings_json      TEXT,
  rev                BIGINT NOT NULL DEFAULT 0,
  created_by         TEXT NOT NULL REFERENCES users (id),
  created_at         BIGINT NOT NULL,
  updated_at         BIGINT NOT NULL,
  deleted_at         BIGINT, public_enabled BIGINT NOT NULL DEFAULT 0 CHECK (public_enabled IN (0, 1)), public_code TEXT CHECK (public_code IS NULL OR length(public_code) = 6), tags_json TEXT CHECK (tags_json IS NULL OR length(tags_json) <= 1000), general_ended_at BIGINT, first_revealed_at BIGINT, makeup_base_json TEXT,
  CHECK (status <> 'closed' OR flushed_at IS NOT NULL),
  CHECK (kind <> 'exam' OR anonymous = 0),
  CHECK (status NOT IN ('open', 'closing', 'flushing', 'flush_failed') OR hard_close_at IS NOT NULL)
);

CREATE TABLE activity_items (
  id                  TEXT PRIMARY KEY NOT NULL,
  activity_id         TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  sort                BIGINT NOT NULL DEFAULT 0,
  type                TEXT NOT NULL CHECK (type IN ('single', 'multi', 'text', 'image')),
  prompt              TEXT NOT NULL DEFAULT '' CHECK (length(prompt) <= 5000),
  media_file_id       TEXT,
  points              DOUBLE PRECISION,
  correct_text        TEXT,
  require_image       BIGINT NOT NULL DEFAULT 0 CHECK (require_image IN (0, 1)),
  max_chars           BIGINT NOT NULL DEFAULT 1000 CHECK (max_chars BETWEEN 1 AND 1000),
  explanation_file_id TEXT
, allow_other BIGINT NOT NULL DEFAULT 0 CHECK (allow_other IN (0, 1)), draw_group TEXT, ext_type TEXT CHECK (ext_type IS NULL OR ext_type IN ('hotspot', 'numeric')), spec_json TEXT CHECK (spec_json IS NULL OR length(spec_json) <= 8000), full_credit_run BIGINT, ext_kind TEXT CHECK (ext_kind IS NULL OR length(ext_kind) BETWEEN 1 AND 32));

CREATE TABLE item_options (
  id            TEXT PRIMARY KEY NOT NULL,
  item_id       TEXT NOT NULL REFERENCES activity_items (id) ON DELETE CASCADE,
  sort          BIGINT NOT NULL DEFAULT 0,
  label         TEXT NOT NULL CHECK (length(label) <= 500),
  media_file_id TEXT,
  is_correct    BIGINT NOT NULL DEFAULT 0 CHECK (is_correct IN (0, 1))
, misconception TEXT);

CREATE TABLE activity_group_snapshots (
  activity_id TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  run_no      BIGINT NOT NULL,
  group_id    TEXT NOT NULL,
  group_name  TEXT NOT NULL,
  user_id     TEXT NOT NULL,
  PRIMARY KEY (activity_id, run_no, user_id)
);

CREATE TABLE submissions (
  id             TEXT PRIMARY KEY NOT NULL,
  activity_id    TEXT NOT NULL REFERENCES activities (id),
  run_no         BIGINT NOT NULL,
  respondent_key TEXT NOT NULL CHECK (respondent_key LIKE 'u:%' OR respondent_key LIKE 'g:%'),
  user_id        TEXT NOT NULL REFERENCES users (id),
  group_id       TEXT,
  status         TEXT NOT NULL CHECK (status IN ('in_progress', 'submitted', 'graded')),
  started_at     BIGINT,
  submitted_at   BIGINT,
  auto_score     DOUBLE PRECISION,
  manual_score   DOUBLE PRECISION,
  total_score    DOUBLE PRECISION,
  order_seed     BIGINT,
  rev            BIGINT NOT NULL DEFAULT 1 CHECK (rev >= 1), assigned_json TEXT,
  CHECK ((respondent_key LIKE 'g:%') = (group_id IS NOT NULL))
);

CREATE TABLE responses (
  id             TEXT PRIMARY KEY NOT NULL,
  submission_id  TEXT NOT NULL REFERENCES submissions (id),
  activity_id    TEXT NOT NULL REFERENCES activities (id),
  item_id        TEXT NOT NULL REFERENCES activity_items (id),
  run_no         BIGINT NOT NULL,
  respondent_key TEXT NOT NULL,
  -- Kept even for anonymous items (D-05); no API or export ever returns it for those.
  user_id        TEXT NOT NULL REFERENCES users (id),
  group_id       TEXT,
  answer_json    TEXT NOT NULL,
  is_correct     BIGINT CHECK (is_correct IS NULL OR is_correct IN (0, 1)),
  score          DOUBLE PRECISION,
  graded_by      TEXT,
  graded_at      BIGINT,
  submitted_at   BIGINT NOT NULL,
  rev            BIGINT NOT NULL DEFAULT 1 CHECK (rev >= 1), grade_rev BIGINT NOT NULL DEFAULT 0 CHECK (grade_rev >= 0),
  CHECK ((graded_by IS NULL) = (graded_at IS NULL))
);

CREATE TABLE export_jobs (
  id           TEXT PRIMARY KEY NOT NULL,
  course_id    TEXT NOT NULL REFERENCES courses (id),
  requested_by TEXT NOT NULL REFERENCES users (id),
  kind         TEXT NOT NULL CHECK (kind IN ('grade_summary', 'attendance', 'activity_result', 'exam_scores', 'weighted_grades', 'peer_result', 'roster_groups', 'homework_zip')),
  format       TEXT NOT NULL CHECK (format IN ('csv', 'xlsx', 'zip')),
  params_json  TEXT NOT NULL DEFAULT '{}',
  status       TEXT NOT NULL DEFAULT 'queued' CHECK (status IN ('queued', 'running', 'done', 'failed', 'expired')),
  r2_key       TEXT,
  file_name    TEXT,
  row_count    BIGINT,
  error_code   TEXT,
  attempts     BIGINT NOT NULL DEFAULT 0,
  created_at   BIGINT NOT NULL,
  finished_at  BIGINT,
  expires_at   BIGINT,
  CHECK (status <> 'done' OR (r2_key IS NOT NULL AND expires_at IS NOT NULL))
);

CREATE TABLE files (
  id            TEXT PRIMARY KEY NOT NULL,
  owner_id      TEXT NOT NULL REFERENCES users (id),
  course_id     TEXT REFERENCES courses (id),
  purpose       TEXT NOT NULL CHECK (purpose IN ('item_media', 'option_media', 'answer_image', 'announcement', 'assignment_submission', 'assignment_brief', 'explanation')),
  r2_key        TEXT NOT NULL UNIQUE,
  content_type  TEXT NOT NULL,
  size_bytes    BIGINT NOT NULL CHECK (size_bytes >= 0),
  original_name TEXT CHECK (original_name IS NULL OR length(original_name) <= 200),
  status        TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'committed', 'orphaned')),
  created_at    BIGINT NOT NULL,
  committed_at  BIGINT,
  CHECK ((status = 'pending') = (committed_at IS NULL) OR status = 'orphaned')
);

CREATE TABLE attachments (
  owner_type TEXT NOT NULL CHECK (owner_type IN ('announcement', 'assignment')),
  owner_id   TEXT NOT NULL,
  file_id    TEXT NOT NULL REFERENCES files (id),
  sort       BIGINT NOT NULL DEFAULT 0,
  PRIMARY KEY (owner_type, owner_id, file_id)
);

CREATE TABLE assignments (
  id         TEXT PRIMARY KEY NOT NULL,
  course_id  TEXT NOT NULL REFERENCES courses (id),
  title      TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  body       TEXT NOT NULL DEFAULT '' CHECK (length(body) <= 10000),
  due_at     BIGINT,
  status     TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'published', 'closed')),
  rev        BIGINT NOT NULL DEFAULT 0,
  created_by TEXT NOT NULL REFERENCES users (id),
  created_at BIGINT NOT NULL,
  updated_at BIGINT NOT NULL,
  deleted_at BIGINT
, max_score DOUBLE PRECISION CHECK (max_score IS NULL OR (max_score > 0 AND max_score <= 1000)), scores_released BIGINT NOT NULL DEFAULT 0 CHECK (scores_released IN (0, 1)));

CREATE TABLE assignment_submissions (
  assignment_id TEXT NOT NULL REFERENCES assignments (id),
  user_id       TEXT NOT NULL REFERENCES users (id),
  file_id       TEXT NOT NULL REFERENCES files (id),
  submitted_at  BIGINT NOT NULL,
  version       BIGINT NOT NULL DEFAULT 1 CHECK (version >= 1), score DOUBLE PRECISION CHECK (score IS NULL OR score >= 0), feedback TEXT NOT NULL DEFAULT '' CHECK (length(feedback) <= 2000), graded_by TEXT REFERENCES users (id), graded_at BIGINT,
  PRIMARY KEY (assignment_id, user_id)
);

CREATE TABLE groups (
  id         TEXT PRIMARY KEY NOT NULL,
  course_id  TEXT NOT NULL REFERENCES courses (id),
  name       TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 30),
  sort       BIGINT NOT NULL DEFAULT 0,
  created_at BIGINT NOT NULL,
  deleted_at BIGINT
);

CREATE TABLE group_members (
  group_id  TEXT NOT NULL REFERENCES groups (id),
  user_id   TEXT NOT NULL REFERENCES users (id),
  -- Redundant copy of groups.course_id so one student belongs to at most one group per course.
  course_id TEXT NOT NULL REFERENCES courses (id),
  PRIMARY KEY (group_id, user_id)
);

CREATE TABLE announcements (
  id           TEXT PRIMARY KEY NOT NULL,
  course_id    TEXT NOT NULL REFERENCES courses (id),
  title        TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 100),
  body         TEXT NOT NULL DEFAULT '' CHECK (length(body) <= 10000),
  author_id    TEXT NOT NULL REFERENCES users (id),
  rev          BIGINT NOT NULL DEFAULT 0,
  published_at BIGINT NOT NULL,
  updated_at   BIGINT NOT NULL,
  deleted_at   BIGINT
);

CREATE TABLE announcement_reads (
  announcement_id TEXT NOT NULL REFERENCES announcements (id),
  user_id         TEXT NOT NULL REFERENCES users (id),
  read_at         BIGINT NOT NULL,
  PRIMARY KEY (announcement_id, user_id)
);

CREATE TABLE device_tokens (
  token       TEXT PRIMARY KEY NOT NULL CHECK (length(token) BETWEEN 20 AND 4096),
  user_id     TEXT NOT NULL REFERENCES users (id),
  platform    TEXT NOT NULL CHECK (platform IN ('ios', 'android')),
  app_version TEXT CHECK (app_version IS NULL OR length(app_version) <= 40),
  created_at  BIGINT NOT NULL,
  updated_at  BIGINT NOT NULL
);

CREATE TABLE peer_criteria (
  id                TEXT PRIMARY KEY NOT NULL,
  activity_id       TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  sort              BIGINT NOT NULL DEFAULT 0,
  name              TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 50),
  -- D-01: scores run 1..max_score, max_score 1..30 (default 10).
  max_score         BIGINT NOT NULL DEFAULT 10 CHECK (max_score BETWEEN 1 AND 30),
  -- Optional per-score descriptions (T-PEER-02): JSON array, index 0 describes score 1.
  descriptions_json TEXT,
  rating_enabled    BIGINT NOT NULL DEFAULT 1 CHECK (rating_enabled IN (0, 1)),
  comment_enabled   BIGINT NOT NULL DEFAULT 1 CHECK (comment_enabled IN (0, 1)),
  CHECK (rating_enabled = 1 OR comment_enabled = 1)
);

CREATE TABLE peer_targets (
  activity_id TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  run_no      BIGINT NOT NULL DEFAULT 1,
  group_id    TEXT NOT NULL,
  opened_at   BIGINT NOT NULL,
  closed_at   BIGINT,
  PRIMARY KEY (activity_id, group_id, opened_at)
);

CREATE TABLE peer_reviews (
  id              TEXT PRIMARY KEY NOT NULL,
  activity_id     TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  run_no          BIGINT NOT NULL DEFAULT 1,
  reviewer_id     TEXT NOT NULL,
  target_group_id TEXT,
  target_user_id  TEXT,
  criterion_id    TEXT NOT NULL,
  score           BIGINT CHECK (score IS NULL OR score BETWEEN 1 AND 30),
  comment         TEXT CHECK (comment IS NULL OR length(comment) <= 1000),
  submitted_at    BIGINT NOT NULL,
  rev             BIGINT NOT NULL DEFAULT 1,
  CHECK ((target_group_id IS NULL) <> (target_user_id IS NULL))
);

CREATE TABLE platform_settings (
  key        TEXT PRIMARY KEY NOT NULL,
  value_json TEXT NOT NULL,
  updated_at BIGINT NOT NULL,
  updated_by TEXT
);

CREATE TABLE course_meetings (
  id          TEXT PRIMARY KEY NOT NULL,
  course_id   TEXT NOT NULL REFERENCES courses (id) ON DELETE CASCADE,
  weekday     BIGINT NOT NULL CHECK (weekday BETWEEN 0 AND 6),
  period_from BIGINT NOT NULL CHECK (period_from BETWEEN 0 AND 19),
  period_to   BIGINT NOT NULL CHECK (period_to BETWEEN 0 AND 19),
  location    TEXT CHECK (location IS NULL OR length(location) <= 50),
  sort        BIGINT NOT NULL DEFAULT 0,
  created_at  BIGINT NOT NULL,
  CHECK (period_to >= period_from)
);

CREATE TABLE guests (
  id          TEXT PRIMARY KEY NOT NULL REFERENCES users (id),
  activity_id TEXT NOT NULL REFERENCES activities (id),
  token_hash  TEXT NOT NULL UNIQUE,
  created_at  BIGINT NOT NULL
);

CREATE TABLE personal_timetable_entries (
  id          TEXT PRIMARY KEY,
  user_id     TEXT NOT NULL REFERENCES users(id),
  title       TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 100),
  weekday     BIGINT NOT NULL CHECK (weekday BETWEEN 0 AND 6),
  period_from BIGINT NOT NULL CHECK (period_from >= 0),
  period_to   BIGINT NOT NULL CHECK (period_to >= period_from),
  location    TEXT CHECK (location IS NULL OR length(location) <= 50),
  teacher     TEXT CHECK (teacher IS NULL OR length(teacher) <= 50),
  sort        BIGINT NOT NULL DEFAULT 0,
  created_at  BIGINT NOT NULL
);

CREATE TABLE friendships (
  user_lo      TEXT NOT NULL REFERENCES users(id),
  user_hi      TEXT NOT NULL REFERENCES users(id),
  requested_by TEXT NOT NULL REFERENCES users(id),
  status       TEXT NOT NULL CHECK (status IN ('pending', 'accepted')),
  created_at   BIGINT NOT NULL,
  accepted_at  BIGINT,
  PRIMARY KEY (user_lo, user_hi),
  CHECK (user_lo < user_hi),
  CHECK (requested_by IN (user_lo, user_hi))
);

CREATE TABLE user_identities (
  provider   TEXT NOT NULL CHECK (provider IN ('google', 'apple', 'sso', 'school')),
  subject    TEXT NOT NULL CHECK (length(subject) BETWEEN 1 AND 255),
  user_id    TEXT NOT NULL REFERENCES users(id),
  email      TEXT,
  created_at BIGINT NOT NULL,
  PRIMARY KEY (provider, subject)
);

CREATE TABLE user_passkeys (
  id           TEXT PRIMARY KEY,               -- credential id (base64url)
  user_id      TEXT NOT NULL REFERENCES users(id),
  public_key   TEXT NOT NULL,                  -- COSE public key (base64url)
  counter      BIGINT NOT NULL DEFAULT 0,
  transports   TEXT,                           -- JSON array
  name         TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 60),
  created_at   BIGINT NOT NULL,
  last_used_at BIGINT
);

CREATE TABLE webauthn_challenges (
  id         TEXT PRIMARY KEY,
  user_id    TEXT NOT NULL REFERENCES users(id),
  kind       TEXT NOT NULL CHECK (kind IN ('register', 'verify')),
  challenge  TEXT NOT NULL,
  expires_at BIGINT NOT NULL
);

CREATE TABLE session_second_factors (
  family_id   TEXT PRIMARY KEY,
  user_id     TEXT NOT NULL REFERENCES users(id),
  verified_at BIGINT NOT NULL
);

CREATE TABLE grade_schemes (
  course_id           TEXT PRIMARY KEY NOT NULL REFERENCES courses (id),
  config_json         TEXT NOT NULL,
  visible_to_students BIGINT NOT NULL DEFAULT 0 CHECK (visible_to_students IN (0, 1)),
  rev                 BIGINT NOT NULL DEFAULT 0,
  updated_by          TEXT,
  updated_at          BIGINT NOT NULL
);

CREATE TABLE user_consents (
  user_id     TEXT NOT NULL REFERENCES users(id),
  version     TEXT NOT NULL CHECK (length(version) BETWEEN 1 AND 32),
  accepted_at BIGINT NOT NULL,
  PRIMARY KEY (user_id, version)
);

CREATE TABLE alert_settings (
  course_id   TEXT PRIMARY KEY NOT NULL REFERENCES courses (id),
  config_json TEXT NOT NULL,
  rev         BIGINT NOT NULL DEFAULT 0,
  updated_by  TEXT,
  updated_at  BIGINT NOT NULL
);

CREATE TABLE learning_alerts (
  id            TEXT PRIMARY KEY NOT NULL,
  course_id     TEXT NOT NULL REFERENCES courses (id),
  user_id       TEXT NOT NULL REFERENCES users (id),
  rule          TEXT NOT NULL CHECK (rule IN ('consecutive_absence', 'absence_rate', 'answer_rate', 'grade', 'overdue_homework')),
  -- The measured value when it last fired (count, percent or score), for display and reports.
  value         DOUBLE PRECISION NOT NULL,
  threshold     DOUBLE PRECISION NOT NULL,
  status        TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'cared', 'resolved')),
  note          TEXT,
  triggered_at  BIGINT NOT NULL,
  -- Last daily run that still saw the condition; cleared_at = the first run that no longer did.
  checked_at    BIGINT NOT NULL,
  cleared_at    BIGINT,
  handled_by    TEXT,
  handled_at    BIGINT,
  care_sent_at  BIGINT,
  -- Episodes so far (1 on insert, +1 per re-open): keys the push dedupe and the care-message limit.
  episode       BIGINT NOT NULL DEFAULT 1,
  rev           BIGINT NOT NULL DEFAULT 0,
  created_at    BIGINT NOT NULL,
  updated_at    BIGINT NOT NULL
);

CREATE TABLE school_sso (
  school_id              TEXT PRIMARY KEY NOT NULL REFERENCES schools(id),
  enabled                BIGINT NOT NULL DEFAULT 0 CHECK (enabled IN (0, 1)),
  button_label           TEXT CHECK (button_label IS NULL OR length(button_label) BETWEEN 1 AND 40),
  issuer                 TEXT,
  authorization_endpoint TEXT NOT NULL,
  token_endpoint         TEXT NOT NULL,
  userinfo_endpoint      TEXT,
  jwks_uri               TEXT,
  client_id              TEXT NOT NULL,
  client_secret_sealed   TEXT,
  scopes                 TEXT NOT NULL DEFAULT 'openid email profile',
  claims_json            TEXT NOT NULL DEFAULT '{}',
  email_domains_json     TEXT NOT NULL DEFAULT '[]',
  updated_at             BIGINT NOT NULL,
  updated_by             TEXT
);

CREATE TABLE sso_flows (
  state_hash     TEXT PRIMARY KEY NOT NULL,
  school_id      TEXT NOT NULL,
  nonce          TEXT NOT NULL,
  code_verifier  TEXT NOT NULL,
  client         TEXT NOT NULL CHECK (client IN ('web', 'native')),
  binding_hash   TEXT NOT NULL,
  return_to      TEXT,
  expires_at     BIGINT NOT NULL,
  consumed_at    BIGINT,
  created_at     BIGINT NOT NULL
);

CREATE TABLE sso_handoffs (
  code_hash      TEXT PRIMARY KEY NOT NULL,
  user_id        TEXT NOT NULL REFERENCES users(id),
  binding_hash   TEXT NOT NULL,
  created        BIGINT NOT NULL DEFAULT 0 CHECK (created IN (0, 1)),
  expires_at     BIGINT NOT NULL,
  consumed_at    BIGINT,
  created_at     BIGINT NOT NULL
, auth_token_version BIGINT);

CREATE TABLE school_roster_sources (
  school_id     TEXT PRIMARY KEY NOT NULL REFERENCES schools(id),
  enabled       BIGINT NOT NULL DEFAULT 0 CHECK (enabled IN (0, 1)),
  url           TEXT NOT NULL,
  token_sealed  TEXT,
  term          TEXT NOT NULL CHECK (length(term) BETWEEN 1 AND 20),
  -- A sync in progress: the next page to fetch (NULL = start over at the next run).
  cursor        TEXT,
  last_run_at   BIGINT,
  updated_at    BIGINT NOT NULL,
  updated_by    TEXT
);

CREATE TABLE school_roster_syncs (
  id            TEXT PRIMARY KEY NOT NULL,
  school_id     TEXT NOT NULL REFERENCES schools(id),
  source        TEXT NOT NULL CHECK (source IN ('upload', 'api')),
  term          TEXT NOT NULL,
  status        TEXT NOT NULL CHECK (status IN ('done', 'failed')),
  summary_json  TEXT NOT NULL,
  created_by    TEXT,
  created_at    BIGINT NOT NULL
);

CREATE TABLE discussion_topics (
  id           TEXT PRIMARY KEY NOT NULL,
  course_id    TEXT NOT NULL REFERENCES courses (id),
  title        TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 100),
  body         TEXT NOT NULL DEFAULT '' CHECK (length(body) <= 5000),
  author_id    TEXT NOT NULL REFERENCES users (id),
  replies_open BIGINT NOT NULL DEFAULT 1 CHECK (replies_open IN (0, 1)),
  created_at   BIGINT NOT NULL,
  updated_at   BIGINT NOT NULL,
  deleted_at   BIGINT
);

CREATE TABLE discussion_replies (
  id         TEXT PRIMARY KEY NOT NULL,
  topic_id   TEXT NOT NULL REFERENCES discussion_topics (id),
  author_id  TEXT NOT NULL REFERENCES users (id),
  body       TEXT NOT NULL CHECK (length(body) BETWEEN 1 AND 2000),
  created_at BIGINT NOT NULL,
  deleted_at BIGINT
);

CREATE TABLE course_messages (
  id         TEXT PRIMARY KEY NOT NULL,
  course_id  TEXT NOT NULL REFERENCES courses (id),
  student_id TEXT NOT NULL REFERENCES users (id),
  sender_id  TEXT NOT NULL REFERENCES users (id),
  body       TEXT NOT NULL CHECK (length(body) BETWEEN 1 AND 2000),
  created_at BIGINT NOT NULL
);

CREATE TABLE exam_monitor_events (
  id           TEXT PRIMARY KEY NOT NULL,
  activity_id  TEXT NOT NULL REFERENCES activities (id),
  run_no       BIGINT NOT NULL,
  user_id      TEXT NOT NULL REFERENCES users (id),
  kind         TEXT NOT NULL CHECK (kind IN ('device', 'leave', 'multi_device')),
  client_id    TEXT NOT NULL CHECK (length(client_id) BETWEEN 1 AND 80),
  device_id    TEXT CHECK (device_id IS NULL OR length(device_id) <= 64),
  client       TEXT CHECK (client IS NULL OR client IN ('web', 'ios', 'android', 'other')),
  left_at      BIGINT,
  returned_at  BIGINT,
  duration_ms  BIGINT CHECK (duration_ms IS NULL OR duration_ms >= 0),
  device_count BIGINT,
  suspicious   BIGINT NOT NULL DEFAULT 0 CHECK (suspicious IN (0, 1)),
  received_at  BIGINT NOT NULL
, os TEXT
  CHECK (os IS NULL OR os IN ('windows', 'macos', 'linux', 'chromeos', 'ios', 'android', 'other')), browser TEXT
  CHECK (browser IS NULL OR browser IN ('chrome', 'edge', 'firefox', 'safari', 'opera', 'samsung', 'other')), picker BIGINT CHECK (picker IS NULL OR picker = 1));

CREATE TABLE calendar_feeds (
  user_id             TEXT PRIMARY KEY NOT NULL REFERENCES users (id),
  token               TEXT NOT NULL CHECK (length(token) = 43),
  include_assignments BIGINT NOT NULL DEFAULT 0 CHECK (include_assignments IN (0, 1)),
  created_at          BIGINT NOT NULL,
  updated_at          BIGINT NOT NULL,
  last_fetched_at     BIGINT
);

CREATE TABLE question_import_keys (
  actor_id    TEXT NOT NULL,
  idem_key    TEXT NOT NULL,
  course_id   TEXT NOT NULL,
  body_hash   TEXT NOT NULL,
  result_json TEXT NOT NULL,
  created_at  BIGINT NOT NULL,
  PRIMARY KEY (actor_id, idem_key)
);

CREATE TABLE exam_item_assignments (
  activity_id TEXT NOT NULL,
  run_no      BIGINT NOT NULL,
  user_id     TEXT NOT NULL,
  item_id     TEXT NOT NULL,
  draw_group  TEXT NOT NULL,
  PRIMARY KEY (activity_id, run_no, user_id, item_id)
);

CREATE TABLE exam_windows (
  id               TEXT PRIMARY KEY,
  activity_id      TEXT NOT NULL,
  run_no           BIGINT NOT NULL,
  user_id          TEXT NOT NULL,
  extra_sec        BIGINT CHECK (extra_sec IS NULL OR extra_sec BETWEEN 1 AND 10800),
  multiplier_pct   BIGINT CHECK (multiplier_pct IS NULL OR (multiplier_pct BETWEEN 110 AND 300 AND multiplier_pct % 5 = 0)),
  makeup_starts_at BIGINT,
  makeup_ends_at   BIGINT,
  reason           TEXT NOT NULL CHECK (reason IN ('accommodation', 'leave', 'other')),
  note             TEXT,
  created_by       TEXT NOT NULL,
  created_at       BIGINT NOT NULL,
  updated_at       BIGINT NOT NULL,
  rev              BIGINT NOT NULL DEFAULT 1,
  CHECK (extra_sec IS NULL OR multiplier_pct IS NULL),
  CHECK ((makeup_starts_at IS NULL) = (makeup_ends_at IS NULL)),
  CHECK (makeup_starts_at IS NULL OR makeup_ends_at > makeup_starts_at),
  CHECK (extra_sec IS NOT NULL OR multiplier_pct IS NOT NULL OR makeup_starts_at IS NOT NULL)
);

CREATE TABLE teacher_applications (
  id            TEXT PRIMARY KEY,
  user_id       TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  school_id     TEXT REFERENCES schools (id),
  status        TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'withdrawn')),
  reject_reason TEXT CHECK (reject_reason IS NULL OR length(reject_reason) BETWEEN 1 AND 500),
  reviewed_by   TEXT REFERENCES users (id),
  reviewed_at   BIGINT,
  closed_via    TEXT CHECK (closed_via IS NULL OR closed_via IN ('self', 'admin', 'sso', 'roster', 'merge', 'ban', 'delete')),
  created_at    BIGINT NOT NULL,
  updated_at    BIGINT NOT NULL, school_email BIGINT NOT NULL DEFAULT 0, auto_rule TEXT CHECK (auto_rule IS NULL OR auto_rule = 'staff_email'),
  CHECK ((status = 'pending') = (closed_via IS NULL)),
  CHECK ((status = 'rejected') = (reject_reason IS NOT NULL))
);

CREATE TABLE seb_settings (
  activity_id   TEXT PRIMARY KEY NOT NULL,
  mode          TEXT NOT NULL CHECK (mode IN ('off', 'record', 'required')),
  verify        TEXT NOT NULL CHECK (verify IN ('config_key', 'browser_exam_key', 'either', 'both')),
  bek_json      TEXT NOT NULL DEFAULT '[]',
  template_xml  TEXT,
  options_json  TEXT NOT NULL DEFAULT '{}',
  quit_hash     TEXT,
  tat_mode      TEXT NOT NULL DEFAULT 'off' CHECK (tat_mode IN ('off', 'record', 'required')),
  tat_options_json TEXT NOT NULL DEFAULT '{}',
  updated_by    TEXT NOT NULL,
  updated_at    BIGINT NOT NULL
, strict_nonce BIGINT NOT NULL DEFAULT 0, ip_allow_json TEXT NOT NULL DEFAULT '[]', proctor_password_sealed TEXT);

CREATE TABLE seb_exemptions (
  activity_id TEXT NOT NULL,
  user_id     TEXT NOT NULL,
  set_by      TEXT NOT NULL,
  set_at      BIGINT NOT NULL,
  PRIMARY KEY (activity_id, user_id)
);

CREATE TABLE seb_events (
  id          TEXT PRIMARY KEY NOT NULL,
  activity_id TEXT NOT NULL,
  user_id     TEXT NOT NULL,
  reason      TEXT NOT NULL,
  enforced    BIGINT NOT NULL,
  user_agent  TEXT,
  created_at  BIGINT NOT NULL
);

CREATE TABLE seb_logins (
  id           TEXT PRIMARY KEY NOT NULL,
  activity_id  TEXT NOT NULL,
  user_id      TEXT NOT NULL,
  config_key   TEXT,
  created_at   BIGINT NOT NULL,
  used_at      BIGINT
, short_hash TEXT, settings_key TEXT, fetched_at BIGINT);

CREATE TABLE course_seen (
  user_id   TEXT    NOT NULL,
  course_id TEXT    NOT NULL,
  tab       TEXT    NOT NULL CHECK (tab IN ('discussions')),
  seen_at   BIGINT NOT NULL,
  PRIMARY KEY (user_id, course_id, tab)
);

CREATE TABLE course_copies (
  actor_id         TEXT NOT NULL,
  idem_key         TEXT NOT NULL,
  source_course_id TEXT NOT NULL,
  body_hash        TEXT NOT NULL,
  new_course_id    TEXT NOT NULL,
  files_json       TEXT NOT NULL DEFAULT '{}',
  result_json      TEXT,
  created_at       BIGINT NOT NULL,
  PRIMARY KEY (actor_id, idem_key)
);

CREATE TABLE merge_refusals (
  request_id   TEXT PRIMARY KEY,
  from_user_id TEXT NOT NULL,
  to_user_id   TEXT NOT NULL,
  reason       TEXT NOT NULL,
  created_at   BIGINT NOT NULL
);

CREATE TABLE uniauth_terms (
  document   TEXT PRIMARY KEY,
  version    TEXT NOT NULL,
  changed_at BIGINT NOT NULL
);

CREATE TABLE roster_freezes (
  id               TEXT PRIMARY KEY NOT NULL,
  course_id        TEXT NOT NULL REFERENCES courses (id),
  frozen_at        BIGINT NOT NULL,
  frozen_by        TEXT NOT NULL,
  student_count    BIGINT NOT NULL,
  student_ids_json TEXT NOT NULL,
  unfrozen_at      BIGINT,
  unfrozen_by      TEXT
);

CREATE TABLE roster_diffs (
  id            TEXT PRIMARY KEY NOT NULL,
  course_id     TEXT NOT NULL REFERENCES courses (id),
  source        TEXT NOT NULL CHECK (source IN ('import', 'sync')),
  applied       BIGINT NOT NULL DEFAULT 1 CHECK (applied IN (0, 1)),
  added_json    TEXT NOT NULL DEFAULT '[]',
  removed_json  TEXT NOT NULL DEFAULT '[]',
  missing_json  TEXT NOT NULL DEFAULT '[]',
  created_by    TEXT NOT NULL,
  created_at    BIGINT NOT NULL
);

CREATE TABLE export_layouts (
  course_id   TEXT NOT NULL REFERENCES courses (id),
  kind        TEXT NOT NULL,
  user_id     TEXT NOT NULL DEFAULT '',
  config_json TEXT NOT NULL,
  updated_by  TEXT NOT NULL,
  updated_at  BIGINT NOT NULL,
  PRIMARY KEY (course_id, kind, user_id)
);

CREATE TABLE user_school_identities (
  user_id                 TEXT PRIMARY KEY NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  uniauth_school_id       TEXT,
  student_no              TEXT,
  affiliation             TEXT,
  verified_at             BIGINT,
  auto_teacher_blocked_at BIGINT
);

CREATE TABLE activity_learning (
  activity_id          TEXT PRIMARY KEY REFERENCES activities (id) ON DELETE CASCADE,
  confidence           BIGINT NOT NULL DEFAULT 0 CHECK (confidence IN (0, 1)),
  transfer_activity_id TEXT REFERENCES activities (id) ON DELETE SET NULL,
  updated_at           BIGINT NOT NULL
);

CREATE TABLE slide_decks (
  id                  TEXT PRIMARY KEY NOT NULL,
  course_id           TEXT NOT NULL REFERENCES courses (id),
  title               TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  page_count          BIGINT NOT NULL CHECK (page_count >= 1),
  bytes               BIGINT NOT NULL CHECK (bytes >= 1),
  rights_confirmed_at BIGINT NOT NULL,
  created_at          BIGINT NOT NULL,
  ready_at            BIGINT
);

CREATE TABLE slide_pages (
  deck_id      TEXT NOT NULL REFERENCES slide_decks (id),
  page_no      BIGINT NOT NULL CHECK (page_no >= 1),
  content_type TEXT NOT NULL CHECK (content_type IN ('image/webp', 'image/jpeg')),
  size_bytes   BIGINT NOT NULL CHECK (size_bytes >= 1),
  uploaded     BIGINT NOT NULL DEFAULT 0 CHECK (uploaded IN (0, 1)),
  PRIMARY KEY (deck_id, page_no)
);

CREATE TABLE slide_questions (
  activity_id TEXT PRIMARY KEY NOT NULL,
  deck_id     TEXT NOT NULL REFERENCES slide_decks (id),
  page_no     BIGINT NOT NULL,
  created_at  BIGINT NOT NULL
);

CREATE TABLE review_states (
  user_id     TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  item_id     TEXT NOT NULL REFERENCES activity_items (id) ON DELETE CASCADE,
  -- The run whose answer is being reviewed: a reset activity starts over.
  run_no      BIGINT NOT NULL,
  step        BIGINT NOT NULL CHECK (step >= 0),
  due_at      BIGINT,          -- NULL = learned, not asked again
  reviewed_at BIGINT NOT NULL,
  PRIMARY KEY (user_id, item_id)
);

CREATE TABLE study_reminders (
  user_id       TEXT PRIMARY KEY REFERENCES users (id) ON DELETE CASCADE,
  hour          BIGINT NOT NULL CHECK (hour BETWEEN 0 AND 23),
  last_sent_day TEXT,           -- 'YYYY-MM-DD' (Asia/Taipei): at most one a day
  updated_at    BIGINT NOT NULL
);

CREATE TABLE activity_explain (
  activity_id TEXT PRIMARY KEY REFERENCES activities (id) ON DELETE CASCADE,
  updated_at  BIGINT NOT NULL
);

CREATE TABLE study_exams (
  id         TEXT PRIMARY KEY,
  user_id    TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  title      TEXT NOT NULL,
  exam_at    BIGINT NOT NULL,
  created_at BIGINT NOT NULL
);

CREATE TABLE decision_cards (
  activity_id                    TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  run_no                         BIGINT NOT NULL,
  opened_at                      BIGINT NOT NULL,
  round                          BIGINT NOT NULL CHECK (round IN (1, 2)),
  session_id                     TEXT,
  question_id                    TEXT NOT NULL,
  closed_at                      BIGINT NOT NULL,
  thresholds_version             TEXT NOT NULL,
  preset_id                      TEXT NOT NULL,
  n_eligible                     BIGINT NOT NULL,
  n_roster                       BIGINT NOT NULL,
  n_answered                     BIGINT NOT NULL,
  n_correct                      BIGINT NOT NULL,
  correct_rate                   DOUBLE PRECISION,
  correct_rate_roster            DOUBLE PRECISION,
  max_distractor_option_id       TEXT,
  max_distractor_rate_answered   DOUBLE PRECISION,
  max_distractor_rate_roster     DOUBLE PRECISION,
  nonresponse_rate               DOUBLE PRECISION,
  sure_wrong                     BIGINT,
  confidence                     TEXT NOT NULL,
  recommendation_global          TEXT NOT NULL,
  recommendation_shadow_explore  TEXT NOT NULL,
  recommendation_shadow_strict   TEXT NOT NULL,
  recommendation_effective       TEXT NOT NULL,
  teacher_action                 TEXT CHECK (teacher_action IN ('accepted', 'changed', 'ignored')),
  teacher_chosen_action          TEXT CHECK (teacher_chosen_action IN ('discuss', 'verify', 'advance')),
  override_reason                TEXT,
  acted_at                       BIGINT,
  verify_activity_id             TEXT REFERENCES activities (id) ON DELETE SET NULL,
  verify_run_no                  BIGINT,
  repair_answered                BIGINT,
  repair_correct_rate            DOUBLE PRECISION,
  repair_cluster_rate            DOUBLE PRECISION,
  repair_verdict                 TEXT CHECK (repair_verdict IN ('repaired', 'not_repaired', 'insufficient_data')),
  verified_at                    BIGINT,
  PRIMARY KEY (activity_id, run_no, opened_at, round)
);

CREATE TABLE score_corrections (
  id              TEXT PRIMARY KEY NOT NULL,
  course_id       TEXT NOT NULL,
  activity_id     TEXT NOT NULL,
  item_id         TEXT NOT NULL,
  run_no          BIGINT NOT NULL,
  op              TEXT NOT NULL CHECK (op IN ('set_key', 'add_accepted', 'full_credit')),
  key_before_json TEXT NOT NULL,
  key_after_json  TEXT NOT NULL,
  reason          TEXT NOT NULL,
  roster_frozen   BIGINT NOT NULL DEFAULT 0 CHECK (roster_frozen IN (0, 1)),
  actor_id        TEXT NOT NULL,
  -- The request's Idempotency-Key and a hash of what it asked for: a resend returns this row instead of applying again.
  idem_key        TEXT NOT NULL,
  request_hash    TEXT NOT NULL,
  created_at      BIGINT NOT NULL
);

CREATE TABLE score_correction_changes (
  correction_id     TEXT NOT NULL REFERENCES score_corrections (id) ON DELETE CASCADE,
  submission_id     TEXT NOT NULL,
  user_id           TEXT NOT NULL,
  response_id       TEXT,
  item_before       DOUBLE PRECISION,
  item_after        DOUBLE PRECISION,
  total_before      DOUBLE PRECISION,
  total_after       DOUBLE PRECISION,
  -- The hand-given score the teacher chose to replace, and who had given it (both NULL = no hand grade replaced).
  replaced_manual   DOUBLE PRECISION,
  replaced_graded_by TEXT,
  PRIMARY KEY (correction_id, submission_id)
);

CREATE TABLE early_warning_reviews (
  id           TEXT PRIMARY KEY NOT NULL,
  course_id    TEXT NOT NULL,
  user_id      TEXT NOT NULL,
  decision     TEXT NOT NULL CHECK (decision IN ('confirmed', 'excluded')),
  -- The reasons and the records behind them as they stood when the teacher decided.
  reasons_json TEXT NOT NULL,
  -- What the teacher wants the tutor to know; goes on the hand-off sheet.
  note         TEXT,
  decided_by   TEXT NOT NULL,
  decided_at   BIGINT NOT NULL
);

CREATE TABLE assignment_reveals (
  assignment_id  TEXT PRIMARY KEY NOT NULL,
  -- Students respond (and revise) before this; from then on every score of the assignment is visible to its owner.
  until_at       BIGINT NOT NULL,
  allow_revision BIGINT NOT NULL DEFAULT 0 CHECK (allow_revision IN (0, 1)),
  reminded_at    BIGINT,
  enabled_by     TEXT NOT NULL,
  created_at     BIGINT NOT NULL
);

CREATE TABLE assignment_reveal_replies (
  assignment_id    TEXT NOT NULL,
  user_id          TEXT NOT NULL,
  opened_at        BIGINT NOT NULL,
  responded_at     BIGINT,
  -- The line of feedback the student chose to work on, as it read then.
  point            TEXT,
  note             TEXT NOT NULL DEFAULT '',
  -- The submission the response was about, and the revised file (optional). Neither is ever deleted by a resubmission.
  original_file_id TEXT,
  revision_file_id TEXT,
  result           TEXT CHECK (result IN ('accepted', 'rejected')),
  resolved_by      TEXT,
  resolved_at      BIGINT,
  PRIMARY KEY (assignment_id, user_id)
);

CREATE TABLE live_activity_devices (
  device_token TEXT NOT NULL REFERENCES device_tokens (token) ON DELETE CASCADE,
  activity_id  TEXT NOT NULL,
  run_no       BIGINT NOT NULL,
  user_id      TEXT NOT NULL,
  -- iOS: the Live Activity's own ActivityKit push token (FCM sends to it with apns.live_activity_token). NULL on Android.
  apns_token   TEXT,
  created_at   BIGINT NOT NULL,
  PRIMARY KEY (device_token, activity_id)
);

CREATE TABLE cache_versions (
  ns      TEXT PRIMARY KEY NOT NULL,
  version BIGINT NOT NULL DEFAULT 0
);

CREATE TABLE user_blocks (
  blocker_id TEXT NOT NULL,
  blocked_id TEXT NOT NULL,
  created_at BIGINT NOT NULL,
  PRIMARY KEY (blocker_id, blocked_id)
);

CREATE TABLE content_reports (
  id          TEXT PRIMARY KEY NOT NULL,
  reporter_id TEXT NOT NULL,
  kind        TEXT NOT NULL CHECK (kind IN ('reply', 'question', 'user')),
  target_id   TEXT NOT NULL,
  course_id   TEXT,
  reason      TEXT NOT NULL CHECK (reason IN ('spam', 'harassment', 'inappropriate', 'other')),
  note        TEXT CHECK (note IS NULL OR length(note) <= 500),
  status      TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved')),
  resolved_by TEXT,
  resolved_at BIGINT,
  created_at  BIGINT NOT NULL
);

CREATE TABLE exam_monitor_signals (
  id           BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  activity_id  TEXT NOT NULL REFERENCES activities (id),
  run_no       BIGINT NOT NULL,
  user_id      TEXT NOT NULL REFERENCES users (id),
  kind         TEXT NOT NULL CHECK (kind IN ('clipboard', 'fullscreen_exit', 'blur', 'multi_window', 'screenshot', 'recording')),
  action       TEXT CHECK (action IS NULL OR action IN ('paste', 'copy', 'cut')),
  client_id    TEXT NOT NULL CHECK (length(client_id) BETWEEN 1 AND 80),
  device_id    TEXT CHECK (device_id IS NULL OR length(device_id) <= 64),
  client       TEXT CHECK (client IS NULL OR client IN ('web', 'ios', 'android', 'other')),
  at           BIGINT,
  count        BIGINT NOT NULL DEFAULT 1 CHECK (count BETWEEN 1 AND 1000),
  suspicious   BIGINT NOT NULL DEFAULT 0 CHECK (suspicious IN (0, 1)),
  received_at  BIGINT NOT NULL
);

CREATE UNIQUE INDEX ux_users_email ON users (email) WHERE deleted_at IS NULL;
CREATE INDEX ix_users_role ON users (role, created_at);
CREATE INDEX ix_users_school ON users (school_id);
CREATE INDEX ix_users_invite_expiry ON users (invite_expires_at) WHERE invite_expires_at IS NOT NULL;
CREATE UNIQUE INDEX ux_users_username ON users (username) WHERE username IS NOT NULL;
CREATE INDEX ix_rt_family ON refresh_tokens (family_id);
CREATE INDEX ix_rt_user ON refresh_tokens (user_id, revoked_at);
CREATE INDEX ix_rt_expiry ON refresh_tokens (expires_at);
CREATE INDEX ix_ott_user_purpose ON one_time_tokens (user_id, purpose, consumed_at);
CREATE UNIQUE INDEX ux_courses_join_code ON courses (join_code) WHERE join_code IS NOT NULL AND deleted_at IS NULL;
CREATE INDEX ix_courses_owner ON courses (owner_id, created_at DESC);
CREATE INDEX ix_courses_deleted ON courses (deleted_at) WHERE deleted_at IS NOT NULL;
CREATE UNIQUE INDEX ux_courses_school_key ON courses (school_id, external_key) WHERE external_key IS NOT NULL;
CREATE INDEX ix_cm_user ON course_members (user_id, status);
CREATE INDEX ix_cm_course_seat ON course_members (course_id, status, seat_no);
CREATE UNIQUE INDEX ux_cm_course_seat ON course_members (course_id, seat_no) WHERE status = 'active' AND seat_no IS NOT NULL;
CREATE INDEX ix_cm_course_role ON course_members (course_id, course_role, status);
CREATE INDEX ix_ri_course ON roster_imports (course_id, created_at DESC);
CREATE INDEX ix_ri_expiry ON roster_imports (status, expires_at);
CREATE INDEX ix_folders_course ON folders (course_id, sort);
CREATE UNIQUE INDEX ux_folders_auto_date ON folders (course_id, auto_date) WHERE auto_date IS NOT NULL AND deleted_at IS NULL;
CREATE INDEX ix_audit_course ON audit_events (course_id, created_at DESC);
CREATE INDEX ix_audit_actor ON audit_events (actor_id, created_at DESC);
CREATE INDEX ix_audit_created ON audit_events (created_at);
CREATE INDEX ix_qd_created ON queue_dedupe (created_at);
CREATE UNIQUE INDEX ux_cs_course_open ON class_sessions (course_id) WHERE ended_at IS NULL;
CREATE INDEX ix_cs_course_date ON class_sessions (course_id, date);
CREATE INDEX ix_as_course ON attendance_schedules (course_id, created_at DESC);
CREATE INDEX ix_att_course ON attendance_sessions (course_id, created_at DESC);
CREATE INDEX ix_att_due ON attendance_sessions (scheduled_open_at) WHERE status = 'scheduled';
CREATE UNIQUE INDEX ux_att_open ON attendance_sessions (course_id) WHERE status IN ('open', 'closing', 'flushing', 'flush_failed');
CREATE INDEX ix_att_unsettled ON attendance_sessions (status_changed_at) WHERE status IN ('closing', 'flushing', 'flush_failed');
CREATE INDEX ix_att_open_due ON attendance_sessions (closes_at) WHERE status = 'open';
CREATE INDEX ix_att_coords_pending ON attendance_sessions (course_id) WHERE status = 'closed' AND coords_purged_at IS NULL;
CREATE INDEX ix_att_schedule ON attendance_sessions (schedule_id, status) WHERE schedule_id IS NOT NULL;
CREATE INDEX ix_ar_user ON attendance_records (user_id, attendance_id);
CREATE INDEX ix_ar_flag ON attendance_records (attendance_id, gps_flag) WHERE gps_flag = 'out_of_range';
CREATE INDEX ix_act_course_folder ON activities (course_id, folder_id, created_at DESC) WHERE deleted_at IS NULL;
CREATE INDEX ix_act_live ON activities (course_id, status) WHERE status IN ('open', 'closing', 'flushing', 'flush_failed');
CREATE INDEX ix_act_unsettled ON activities (status_changed_at) WHERE status IN ('closing', 'flushing', 'flush_failed');
CREATE INDEX ix_act_hard_cap ON activities (hard_close_at) WHERE status = 'open';
CREATE INDEX ix_act_ends ON activities (ends_at) WHERE status = 'open' AND ends_at IS NOT NULL;
CREATE INDEX ix_act_scheduled ON activities (scheduled_open_at) WHERE status = 'scheduled';
CREATE UNIQUE INDEX ux_act_quick_idem ON activities (created_by, (((settings_json)::jsonb) ->> 'idem_key')) WHERE kind = 'quick' AND (((settings_json)::jsonb) ->> 'idem_key') IS NOT NULL;
CREATE UNIQUE INDEX ux_act_public_code ON activities (public_code) WHERE public_code IS NOT NULL;
CREATE INDEX ix_items_activity ON activity_items (activity_id, sort);
CREATE INDEX ix_opts_item ON item_options (item_id, sort);
CREATE INDEX ix_ags_group ON activity_group_snapshots (activity_id, run_no, group_id);
CREATE UNIQUE INDEX ux_sub ON submissions (activity_id, run_no, respondent_key);
CREATE INDEX ix_sub_user ON submissions (user_id, submitted_at);
CREATE UNIQUE INDEX ux_resp ON responses (item_id, run_no, respondent_key);
CREATE INDEX ix_resp_activity ON responses (activity_id, run_no, item_id);
CREATE INDEX ix_resp_user ON responses (user_id, submitted_at);
CREATE INDEX ix_resp_sub ON responses (submission_id);
CREATE INDEX ix_exp_course ON export_jobs (course_id, created_at DESC);
CREATE INDEX ix_exp_expiry ON export_jobs (expires_at) WHERE status = 'done';
CREATE INDEX ix_files_pending ON files (status, created_at) WHERE status = 'pending';
CREATE INDEX ix_files_orphaned ON files (status) WHERE status = 'orphaned';
CREATE INDEX ix_files_owner ON files (owner_id, created_at);
CREATE INDEX ix_hw_course ON assignments (course_id, due_at);
CREATE UNIQUE INDEX ux_groups_name ON groups (course_id, name) WHERE deleted_at IS NULL;
CREATE INDEX ix_groups_course ON groups (course_id, sort) WHERE deleted_at IS NULL;
CREATE UNIQUE INDEX ux_gm_course_user ON group_members (course_id, user_id);
CREATE INDEX ix_ann_course ON announcements (course_id, published_at DESC) WHERE deleted_at IS NULL;
CREATE INDEX ix_ann_reads_user ON announcement_reads (user_id);
CREATE INDEX ix_dt_user ON device_tokens (user_id);
CREATE INDEX ix_pc_activity ON peer_criteria (activity_id, sort);
CREATE UNIQUE INDEX ux_pt_open ON peer_targets (activity_id, group_id) WHERE closed_at IS NULL;
CREATE UNIQUE INDEX ux_pr ON peer_reviews (activity_id, run_no, reviewer_id, COALESCE(target_group_id, target_user_id), criterion_id);
CREATE INDEX ix_pr_activity ON peer_reviews (activity_id, run_no, submitted_at);
CREATE INDEX ix_cmt_course ON course_meetings (course_id, weekday, period_from);
CREATE UNIQUE INDEX ux_schools_name ON schools (lower(name));
CREATE INDEX ix_guests_activity ON guests (activity_id);
CREATE INDEX ix_pte_user ON personal_timetable_entries (user_id, weekday, period_from);
CREATE INDEX ix_friendships_hi ON friendships (user_hi);
CREATE UNIQUE INDEX ux_identities_user_provider ON user_identities (user_id, provider);
CREATE INDEX ix_passkeys_user ON user_passkeys (user_id);
CREATE UNIQUE INDEX ux_la_course_user_rule ON learning_alerts (course_id, user_id, rule);
CREATE INDEX ix_la_course_status ON learning_alerts (course_id, status, triggered_at DESC);
CREATE INDEX ix_la_triggered ON learning_alerts (triggered_at);
CREATE INDEX ix_sso_flows_expiry ON sso_flows (expires_at);
CREATE INDEX ix_sso_handoffs_expiry ON sso_handoffs (expires_at);
CREATE INDEX ix_roster_syncs_school ON school_roster_syncs (school_id, created_at);
CREATE INDEX ix_dt_course ON discussion_topics (course_id, created_at DESC) WHERE deleted_at IS NULL;
CREATE INDEX ix_dr_topic ON discussion_replies (topic_id, created_at) WHERE deleted_at IS NULL;
CREATE INDEX ix_cm_thread ON course_messages (course_id, student_id, created_at);
CREATE UNIQUE INDEX ux_eme_client ON exam_monitor_events (activity_id, run_no, user_id, client_id);
CREATE INDEX ix_eme_activity ON exam_monitor_events (activity_id, run_no, received_at);
CREATE UNIQUE INDEX ux_calendar_feeds_token ON calendar_feeds (token);
CREATE INDEX ix_question_import_keys_created ON question_import_keys (created_at);
CREATE INDEX ix_eia_item ON exam_item_assignments (activity_id, run_no, item_id);
CREATE UNIQUE INDEX ux_exam_windows_user ON exam_windows (activity_id, run_no, user_id);
CREATE INDEX ix_exam_windows_starts ON exam_windows (makeup_starts_at);
CREATE INDEX ix_exam_windows_ends ON exam_windows (makeup_ends_at);
CREATE INDEX ix_exam_windows_user ON exam_windows (user_id);
CREATE UNIQUE INDEX ux_teacher_apps_pending ON teacher_applications (user_id) WHERE status = 'pending';
CREATE INDEX ix_teacher_apps_user ON teacher_applications (user_id, created_at);
CREATE INDEX ix_teacher_apps_status ON teacher_applications (status, school_id, created_at);
CREATE INDEX ix_seb_events_activity ON seb_events (activity_id, created_at DESC);
CREATE INDEX ix_seb_logins_user ON seb_logins (activity_id, user_id, created_at DESC);
CREATE INDEX ix_guests_created ON guests (created_at);
CREATE INDEX ix_course_copies_created ON course_copies (created_at);
CREATE INDEX ix_merge_refusals_from ON merge_refusals (from_user_id);
CREATE INDEX ix_merge_refusals_to ON merge_refusals (to_user_id);
CREATE INDEX ix_merge_refusals_created ON merge_refusals (created_at);
CREATE UNIQUE INDEX ux_roster_freezes_open ON roster_freezes (course_id) WHERE unfrozen_at IS NULL;
CREATE INDEX ix_roster_freezes_course ON roster_freezes (course_id, frozen_at DESC);
CREATE INDEX ix_roster_diffs_course ON roster_diffs (course_id, created_at DESC);
CREATE UNIQUE INDEX ux_schools_uniauth ON schools (uniauth_id) WHERE uniauth_id IS NOT NULL;
CREATE INDEX ix_slide_decks_course ON slide_decks (course_id, created_at);
CREATE INDEX ix_slide_questions_deck ON slide_questions (deck_id, page_no);
CREATE INDEX ix_study_reminders_hour ON study_reminders (hour);
CREATE INDEX ix_study_exams_user ON study_exams (user_id, exam_at);
CREATE INDEX ix_decision_cards_verify ON decision_cards (verify_activity_id) WHERE verify_activity_id IS NOT NULL;
CREATE UNIQUE INDEX ux_score_corrections_idem ON score_corrections (activity_id, idem_key);
CREATE INDEX ix_score_corrections_activity ON score_corrections (activity_id, created_at DESC);
CREATE INDEX ix_score_correction_changes_user ON score_correction_changes (user_id);
CREATE UNIQUE INDEX ux_early_warning_reviews_student ON early_warning_reviews (course_id, user_id);
CREATE INDEX ix_assignment_reveal_replies_user ON assignment_reveal_replies (user_id);
CREATE INDEX ix_live_activity_devices_activity ON live_activity_devices (activity_id, run_no);
CREATE INDEX ix_seb_logins_short ON seb_logins (activity_id, short_hash) WHERE short_hash IS NOT NULL;
CREATE INDEX ix_user_blocks_blocked ON user_blocks (blocked_id);
CREATE UNIQUE INDEX ux_content_reports_once ON content_reports (reporter_id, kind, target_id);
CREATE INDEX ix_content_reports_course ON content_reports (course_id, status, created_at);
CREATE INDEX ix_content_reports_status ON content_reports (status, created_at);
CREATE UNIQUE INDEX ux_ems_client ON exam_monitor_signals (activity_id, run_no, user_id, client_id);
CREATE UNIQUE INDEX ux_cm_course_student_no ON course_members (course_id, student_no)
  WHERE status = 'active' AND student_no IS NOT NULL AND student_no_state IS DISTINCT FROM 'conflict';
CREATE INDEX ix_cm_removed_no ON course_members (removed_at) WHERE status = 'removed' AND student_no IS NOT NULL;
