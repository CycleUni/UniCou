/**
 * The CourseLive tables as the code in production made them before the event rings and the compact unit tables: frozen text,
 * on purpose not imported from src, so the upgrade test (test/do/courseLive.upgrade.test.ts) starts from what is really there.
 */
export const OLD_COURSE_LIVE_DDL = `
CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT NOT NULL) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS live_units (
  unit_id TEXT PRIMARY KEY,
  kind TEXT NOT NULL,
  run_no INTEGER NOT NULL DEFAULT 1,
  phase TEXT NOT NULL,
  opened_at INTEGER NOT NULL,
  ends_at INTEGER,
  hard_close_at INTEGER NOT NULL,
  effective_end_at INTEGER,
  close_reason TEXT,
  sealed_at INTEGER,
  sealed_count INTEGER,
  sealed_rev_sum INTEGER,
  sealed_sub_count INTEGER,
  flush_step TEXT,
  flush_cursor INTEGER NOT NULL DEFAULT 0,
  flush_attempts INTEGER NOT NULL DEFAULT 0,
  next_retry_at INTEGER,
  purge_after INTEGER,
  phase_changed_at INTEGER NOT NULL,
  config_json TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS live_checkins (
  attendance_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  lseq INTEGER NOT NULL,
  status TEXT NOT NULL,
  leave_type TEXT,
  checked_in_at INTEGER,
  source TEXT NOT NULL,
  lat REAL,
  lng REAL,
  accuracy_m REAL,
  distance_m REAL,
  gps_flag TEXT NOT NULL,
  device_id TEXT,
  updated_by TEXT,
  updated_at INTEGER NOT NULL,
  rev INTEGER NOT NULL,
  mock_location INTEGER,
  PRIMARY KEY (attendance_id, user_id)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS live_submissions (
  activity_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  respondent_key TEXT NOT NULL,
  id TEXT NOT NULL,
  lseq INTEGER NOT NULL,
  user_id TEXT NOT NULL,
  group_id TEXT,
  status TEXT NOT NULL,
  started_at INTEGER,
  submitted_at INTEGER,
  rev INTEGER NOT NULL,
  PRIMARY KEY (activity_id, run_no, respondent_key)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS live_answers (
  item_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  respondent_key TEXT NOT NULL,
  activity_id TEXT NOT NULL,
  id TEXT NOT NULL,
  submission_id TEXT NOT NULL,
  lseq INTEGER NOT NULL,
  user_id TEXT NOT NULL,
  group_id TEXT,
  answer_json TEXT NOT NULL,
  is_correct INTEGER,
  submitted_at INTEGER NOT NULL,
  rev INTEGER NOT NULL,
  PRIMARY KEY (activity_id, run_no, respondent_key, item_id)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS status_outbox (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  unit_id TEXT NOT NULL,
  kind TEXT NOT NULL,
  target TEXT NOT NULL,
  allowed_from TEXT NOT NULL,
  fields_json TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  next_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS idem (
  user_id TEXT NOT NULL,
  key TEXT NOT NULL,
  unit_id TEXT NOT NULL,
  hash TEXT NOT NULL,
  response_json TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, key)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS live_monitor_away (
  activity_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  at INTEGER NOT NULL,
  PRIMARY KEY (activity_id, user_id)
);
CREATE TABLE IF NOT EXISTS live_exam_windows (
  activity_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  user_id TEXT NOT NULL,
  extra_sec INTEGER,
  multiplier_pct INTEGER,
  makeup_starts_at INTEGER,
  makeup_ends_at INTEGER,
  PRIMARY KEY (activity_id, user_id)
);
CREATE TABLE IF NOT EXISTS events (
  seq INTEGER PRIMARY KEY,
  type TEXT NOT NULL,
  audience TEXT NOT NULL,
  data_json TEXT NOT NULL,
  ts INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS live_peer_reviews (
  activity_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  reviewer_id TEXT NOT NULL,
  target_key TEXT NOT NULL,
  criterion_id TEXT NOT NULL,
  id TEXT NOT NULL,
  lseq INTEGER NOT NULL,
  target_group_id TEXT,
  target_user_id TEXT,
  score INTEGER,
  comment TEXT,
  submitted_at INTEGER NOT NULL,
  rev INTEGER NOT NULL,
  PRIMARY KEY (activity_id, run_no, reviewer_id, target_key, criterion_id)
);
CREATE INDEX IF NOT EXISTS ix_lpr_lseq ON live_peer_reviews (activity_id, lseq);
CREATE TABLE IF NOT EXISTS live_peer_targets (
  activity_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  group_id TEXT NOT NULL,
  opened_at INTEGER NOT NULL,
  closed_at INTEGER,
  lseq INTEGER NOT NULL,
  PRIMARY KEY (activity_id, group_id, opened_at)
);
CREATE INDEX IF NOT EXISTS ix_lpt_lseq ON live_peer_targets (activity_id, lseq);
CREATE TABLE IF NOT EXISTS live_exam_drafts (
  activity_id TEXT NOT NULL,
  run_no INTEGER NOT NULL,
  user_id TEXT NOT NULL,
  answers_json TEXT NOT NULL,
  seq INTEGER NOT NULL,
  saved_at INTEGER NOT NULL,
  PRIMARY KEY (activity_id, run_no, user_id)
);
CREATE TABLE IF NOT EXISTS live_feedback (
  user_id TEXT PRIMARY KEY,
  choice TEXT NOT NULL,
  at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS ix_lf_at ON live_feedback (at);
CREATE TABLE IF NOT EXISTS live_feedback_trend (
  minute INTEGER PRIMARY KEY,
  ok INTEGER NOT NULL,
  lost INTEGER NOT NULL,
  fast INTEGER NOT NULL,
  slow INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS live_feedback_state (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  open INTEGER NOT NULL,
  opened_at INTEGER NOT NULL,
  round INTEGER NOT NULL,
  touched_at INTEGER NOT NULL,
  due_at INTEGER
);
CREATE TABLE IF NOT EXISTS live_pulse (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  round INTEGER NOT NULL,
  ends_at INTEGER,
  salt TEXT,
  due_at INTEGER
);
CREATE TABLE IF NOT EXISTS live_pulse_voters (token TEXT PRIMARY KEY) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS live_pulse_counts (
  axis TEXT NOT NULL,
  choice TEXT NOT NULL,
  n INTEGER NOT NULL,
  PRIMARY KEY (axis, choice)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS live_pulse_results (
  round INTEGER PRIMARY KEY,
  at INTEGER NOT NULL,
  responders INTEGER NOT NULL,
  counts_json TEXT
);
CREATE TABLE IF NOT EXISTS live_qa_question (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  text TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  votes INTEGER NOT NULL DEFAULT 0,
  answered INTEGER NOT NULL DEFAULT 0,
  pinned INTEGER NOT NULL DEFAULT 0,
  hidden INTEGER NOT NULL DEFAULT 0,
  dirty INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS ix_lqq_user ON live_qa_question (user_id, created_at);
CREATE TABLE IF NOT EXISTS live_qa_vote (
  question_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  PRIMARY KEY (question_id, user_id)
);
CREATE TABLE IF NOT EXISTS live_qa_state (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  open INTEGER NOT NULL,
  opened_at INTEGER NOT NULL,
  touched_at INTEGER NOT NULL,
  due_at INTEGER
);
ALTER TABLE live_answers ADD COLUMN score REAL;
ALTER TABLE live_submissions ADD COLUMN order_seed INTEGER;
ALTER TABLE live_submissions ADD COLUMN assigned_json TEXT;
ALTER TABLE live_submissions ADD COLUMN from_draft INTEGER;
`;
