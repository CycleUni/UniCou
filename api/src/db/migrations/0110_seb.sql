-- Safe Exam Browser support (docs/05-seb-api.md). Own tables and a high number so it cannot collide with the migrations
-- of the unmerged feature branches; nothing here has a foreign key into the rest of the schema.
--   mode      off | record (log, let through) | required (students without valid SEB keys are refused)
--   verify    which key the request must prove: config_key | browser_exam_key | either | both
--   bek_json  JSON array of allowed Browser Exam Keys (64 hex chars each)
--   template_xml  an uploaded .seb, decrypted, as plist XML (a base for the generated config)
--   options_json  generated-config options (see services/seb/settings.ts); the quit password is kept hashed
--   browser_json  checks made in an ordinary browser (tab switches, clipboard, ...): record only, no app needed
--   tat_mode / tat_options_json  Windows "Take a Test" for the same activity: off | record | required, and its link options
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
  browser_json  TEXT NOT NULL DEFAULT '{}',
  updated_by    TEXT NOT NULL,
  updated_at    INTEGER NOT NULL
);

CREATE TABLE seb_exemptions (
  activity_id TEXT NOT NULL,
  user_id     TEXT NOT NULL,
  set_by      TEXT NOT NULL,
  set_at      INTEGER NOT NULL,
  PRIMARY KEY (activity_id, user_id)
);

CREATE TABLE seb_events (
  id          TEXT PRIMARY KEY NOT NULL,
  activity_id TEXT NOT NULL,
  user_id     TEXT NOT NULL,
  reason      TEXT NOT NULL,
  enforced    INTEGER NOT NULL,
  user_agent  TEXT,
  created_at  INTEGER NOT NULL
);
CREATE INDEX ix_seb_events_activity ON seb_events (activity_id, created_at DESC);
