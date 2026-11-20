-- UniCou migration 0003 — activities, items, options, group snapshots, submissions, responses (SDD §8.3 題目與作答, §11.1).

CREATE TABLE activities (
  id                 TEXT PRIMARY KEY NOT NULL,
  course_id          TEXT NOT NULL REFERENCES courses (id),
  folder_id          TEXT REFERENCES folders (id),
  kind               TEXT NOT NULL CHECK (kind IN ('question', 'quick', 'set', 'exam', 'peer')),
  title              TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  -- `open` and later are written only by the CourseLive DO; `closed` only by its verify statement.
  status             TEXT NOT NULL CHECK (status IN ('draft', 'ready', 'scheduled', 'open', 'closing', 'flushing', 'flush_failed', 'closed')),
  answer_mode        TEXT NOT NULL DEFAULT 'individual' CHECK (answer_mode IN ('individual', 'group')),
  anonymous          INTEGER NOT NULL DEFAULT 0 CHECK (anonymous IN (0, 1)),
  allow_revise       INTEGER NOT NULL DEFAULT 0 CHECK (allow_revise IN (0, 1)),
  revealed           INTEGER NOT NULL DEFAULT 0 CHECK (revealed IN (0, 1)),
  show_names         INTEGER NOT NULL DEFAULT 0 CHECK (show_names IN (0, 1)),
  duration_sec       INTEGER CHECK (duration_sec IS NULL OR duration_sec BETWEEN 1 AND 10800),
  scheduled_open_at  INTEGER,
  scheduled_close_at INTEGER,
  opened_at          INTEGER,
  ends_at            INTEGER,
  closed_at          INTEGER,
  hard_close_at      INTEGER,
  close_reason       TEXT CHECK (close_reason IS NULL OR close_reason IN ('manual', 'timer', 'hard_cap', 'session_end', 'course_deleted')),
  status_changed_at  INTEGER NOT NULL,
  flushed_at         INTEGER,
  response_count     INTEGER,
  submission_count   INTEGER,
  class_session_id   TEXT REFERENCES class_sessions (id),
  run_no             INTEGER NOT NULL DEFAULT 1 CHECK (run_no >= 1),
  settings_json      TEXT,
  rev                INTEGER NOT NULL DEFAULT 0,
  created_by         TEXT NOT NULL REFERENCES users (id),
  created_at         INTEGER NOT NULL,
  updated_at         INTEGER NOT NULL,
  deleted_at         INTEGER,
  CHECK (status <> 'closed' OR flushed_at IS NOT NULL),
  CHECK (kind <> 'exam' OR anonymous = 0),
  CHECK (status NOT IN ('open', 'closing', 'flushing', 'flush_failed') OR hard_close_at IS NOT NULL)
);
CREATE INDEX ix_act_course_folder ON activities (course_id, folder_id, created_at DESC) WHERE deleted_at IS NULL;
CREATE INDEX ix_act_live ON activities (course_id, status) WHERE status IN ('open', 'closing', 'flushing', 'flush_failed');
CREATE INDEX ix_act_unsettled ON activities (status_changed_at) WHERE status IN ('closing', 'flushing', 'flush_failed');
CREATE INDEX ix_act_hard_cap ON activities (hard_close_at) WHERE status = 'open';
CREATE INDEX ix_act_ends ON activities (ends_at) WHERE status = 'open' AND ends_at IS NOT NULL;
CREATE INDEX ix_act_scheduled ON activities (scheduled_open_at) WHERE status = 'scheduled';

CREATE TABLE activity_items (
  id                  TEXT PRIMARY KEY NOT NULL,
  activity_id         TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  sort                INTEGER NOT NULL DEFAULT 0,
  type                TEXT NOT NULL CHECK (type IN ('single', 'multi', 'text', 'image')),
  prompt              TEXT NOT NULL DEFAULT '' CHECK (length(prompt) <= 5000),
  media_file_id       TEXT,
  points              REAL,
  correct_text        TEXT,
  require_image       INTEGER NOT NULL DEFAULT 0 CHECK (require_image IN (0, 1)),
  max_chars           INTEGER NOT NULL DEFAULT 1000 CHECK (max_chars BETWEEN 1 AND 1000),
  explanation_file_id TEXT
);
CREATE INDEX ix_items_activity ON activity_items (activity_id, sort);

CREATE TABLE item_options (
  id            TEXT PRIMARY KEY NOT NULL,
  item_id       TEXT NOT NULL REFERENCES activity_items (id) ON DELETE CASCADE,
  sort          INTEGER NOT NULL DEFAULT 0,
  label         TEXT NOT NULL CHECK (length(label) <= 500),
  media_file_id TEXT,
  is_correct    INTEGER NOT NULL DEFAULT 0 CHECK (is_correct IN (0, 1))
);
CREATE INDEX ix_opts_item ON item_options (item_id, sort);

CREATE TABLE activity_group_snapshots (
  activity_id TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  run_no      INTEGER NOT NULL,
  group_id    TEXT NOT NULL,
  group_name  TEXT NOT NULL,
  user_id     TEXT NOT NULL,
  PRIMARY KEY (activity_id, run_no, user_id)
);

CREATE TABLE submissions (
  id             TEXT PRIMARY KEY NOT NULL,
  activity_id    TEXT NOT NULL REFERENCES activities (id),
  run_no         INTEGER NOT NULL,
  respondent_key TEXT NOT NULL CHECK (respondent_key GLOB 'u:*' OR respondent_key GLOB 'g:*'),
  user_id        TEXT NOT NULL REFERENCES users (id),
  group_id       TEXT,
  status         TEXT NOT NULL CHECK (status IN ('in_progress', 'submitted', 'graded')),
  started_at     INTEGER,
  submitted_at   INTEGER,
  auto_score     REAL,
  manual_score   REAL,
  total_score    REAL,
  order_seed     INTEGER,
  rev            INTEGER NOT NULL DEFAULT 1 CHECK (rev >= 1),
  CHECK ((respondent_key GLOB 'g:*') = (group_id IS NOT NULL))
);
CREATE UNIQUE INDEX ux_sub ON submissions (activity_id, run_no, respondent_key);
CREATE INDEX ix_sub_user ON submissions (user_id, submitted_at);

CREATE TABLE responses (
  id             TEXT PRIMARY KEY NOT NULL,
  submission_id  TEXT NOT NULL REFERENCES submissions (id),
  activity_id    TEXT NOT NULL REFERENCES activities (id),
  item_id        TEXT NOT NULL REFERENCES activity_items (id),
  run_no         INTEGER NOT NULL,
  respondent_key TEXT NOT NULL,
  -- Kept even for anonymous items (D-05); no API or export ever returns it for those.
  user_id        TEXT NOT NULL REFERENCES users (id),
  group_id       TEXT,
  answer_json    TEXT NOT NULL,
  is_correct     INTEGER CHECK (is_correct IS NULL OR is_correct IN (0, 1)),
  score          REAL,
  graded_by      TEXT,
  graded_at      INTEGER,
  submitted_at   INTEGER NOT NULL,
  rev            INTEGER NOT NULL DEFAULT 1 CHECK (rev >= 1),
  CHECK ((graded_by IS NULL) = (graded_at IS NULL))
);
CREATE UNIQUE INDEX ux_resp ON responses (item_id, run_no, respondent_key);
CREATE INDEX ix_resp_activity ON responses (activity_id, run_no, item_id);
CREATE INDEX ix_resp_user ON responses (user_id, submitted_at);
