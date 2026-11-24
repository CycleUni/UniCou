-- UniCou migration 0002 — class sessions and attendance (SDD §8.3 點名, §10.3.8, §11.2).

CREATE TABLE class_sessions (
  id         TEXT PRIMARY KEY NOT NULL,
  course_id  TEXT NOT NULL REFERENCES courses (id),
  date       TEXT NOT NULL CHECK (date GLOB '[0-9][0-9][0-9][0-9]-[0-1][0-9]-[0-3][0-9]'),
  started_at INTEGER NOT NULL,
  ended_at   INTEGER
);
CREATE UNIQUE INDEX ux_cs_course_open ON class_sessions (course_id) WHERE ended_at IS NULL;
CREATE INDEX ix_cs_course_date ON class_sessions (course_id, date);

CREATE TABLE attendance_schedules (
  id          TEXT PRIMARY KEY NOT NULL,
  course_id   TEXT NOT NULL REFERENCES courses (id),
  mode        TEXT NOT NULL CHECK (mode IN ('quick', 'gps')),
  start_date  TEXT NOT NULL,
  end_date    TEXT NOT NULL,
  weekdays    INTEGER NOT NULL CHECK (weekdays BETWEEN 1 AND 127),
  time_of_day TEXT NOT NULL CHECK (time_of_day GLOB '[0-2][0-9]:[0-5][0-9]'),
  timezone    TEXT NOT NULL DEFAULT 'Asia/Taipei',
  on_time_min INTEGER NOT NULL,
  late_min    INTEGER NOT NULL,
  record_late INTEGER NOT NULL DEFAULT 1 CHECK (record_late IN (0, 1)),
  radius_m    INTEGER NOT NULL DEFAULT 100 CHECK (radius_m BETWEEN 10 AND 5000),
  created_by  TEXT NOT NULL REFERENCES users (id),
  created_at  INTEGER NOT NULL,
  deleted_at  INTEGER
);
CREATE INDEX ix_as_course ON attendance_schedules (course_id, created_at DESC);

CREATE TABLE attendance_sessions (
  id                TEXT PRIMARY KEY NOT NULL,
  course_id         TEXT NOT NULL REFERENCES courses (id),
  class_session_id  TEXT REFERENCES class_sessions (id),
  title             TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 100),
  mode              TEXT NOT NULL CHECK (mode IN ('manual', 'quick', 'gps')),
  -- `open` and later are written only by the CourseLive DO (status outbox / verify statement).
  status            TEXT NOT NULL CHECK (status IN ('scheduled', 'open', 'closing', 'flushing', 'flush_failed', 'closed', 'cancelled')),
  on_time_min       INTEGER NOT NULL CHECK (on_time_min BETWEEN 0 AND 180),
  late_min          INTEGER NOT NULL CHECK (late_min BETWEEN 0 AND 180),
  record_late       INTEGER NOT NULL DEFAULT 1 CHECK (record_late IN (0, 1)),
  code_required     INTEGER NOT NULL DEFAULT 0 CHECK (code_required IN (0, 1)),
  center_lat        REAL,
  center_lng        REAL,
  center_accuracy_m REAL,
  radius_m          INTEGER NOT NULL DEFAULT 100 CHECK (radius_m BETWEEN 10 AND 5000),
  scheduled_open_at INTEGER,
  opened_at         INTEGER,
  closes_at         INTEGER,
  closed_at         INTEGER,
  close_reason      TEXT CHECK (close_reason IS NULL OR close_reason IN ('manual', 'timer', 'hard_cap', 'course_deleted')),
  status_changed_at INTEGER NOT NULL,
  flushed_at        INTEGER,
  record_count      INTEGER NOT NULL DEFAULT 0,
  schedule_id       TEXT REFERENCES attendance_schedules (id),
  rev               INTEGER NOT NULL DEFAULT 0,
  created_by        TEXT NOT NULL REFERENCES users (id),
  created_at        INTEGER NOT NULL,
  deleted_at        INTEGER,
  CHECK (status <> 'closed' OR flushed_at IS NOT NULL),
  CHECK (on_time_min + late_min BETWEEN 1 AND 180)
);
CREATE INDEX ix_att_course ON attendance_sessions (course_id, created_at DESC);
CREATE INDEX ix_att_due ON attendance_sessions (scheduled_open_at) WHERE status = 'scheduled';
-- A-10: one live attendance per course until it has settled.
CREATE UNIQUE INDEX ux_att_open ON attendance_sessions (course_id) WHERE status IN ('open', 'closing', 'flushing', 'flush_failed');
CREATE INDEX ix_att_unsettled ON attendance_sessions (status_changed_at) WHERE status IN ('closing', 'flushing', 'flush_failed');
CREATE INDEX ix_att_open_due ON attendance_sessions (closes_at) WHERE status = 'open';

CREATE TABLE attendance_records (
  attendance_id TEXT NOT NULL REFERENCES attendance_sessions (id),
  user_id       TEXT NOT NULL REFERENCES users (id),
  status        TEXT NOT NULL CHECK (status IN ('on_time', 'late', 'absent', 'leave')),
  leave_type    TEXT CHECK (leave_type IS NULL OR length(leave_type) <= 30),
  checked_in_at INTEGER,
  source        TEXT NOT NULL DEFAULT 'system' CHECK (source IN ('self', 'staff', 'system')),
  lat           REAL,
  lng           REAL,
  accuracy_m    REAL,
  distance_m    REAL,
  gps_flag      TEXT NOT NULL DEFAULT 'none' CHECK (gps_flag IN ('none', 'out_of_range', 'low_accuracy', 'confirmed')),
  device_id     TEXT CHECK (device_id IS NULL OR length(device_id) <= 64),
  updated_by    TEXT,
  updated_at    INTEGER NOT NULL,
  rev           INTEGER NOT NULL DEFAULT 0 CHECK (rev >= 0),
  PRIMARY KEY (attendance_id, user_id),
  CHECK (status = 'leave' OR leave_type IS NULL)
);
CREATE INDEX ix_ar_user ON attendance_records (user_id, attendance_id);
CREATE INDEX ix_ar_flag ON attendance_records (attendance_id, gps_flag) WHERE gps_flag = 'out_of_range';
