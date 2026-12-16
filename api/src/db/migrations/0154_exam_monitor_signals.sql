-- Exam proctoring signals (SDD §22.28 / §22.30): the SEB page's "standard" level is the exam monitor (T-EXAM-09), behind
-- its one switch and its one notice, on the Web and in the Android / iOS App; the SEB page's own browser checks are gone.
--
-- 1) Signals that are not a leave. exam_monitor_events.kind has a CHECK constraint (0005) that SQLite cannot change
--    without rebuilding the table, so they get a table of their own; the monitor reads both.
--      clipboard        paste / copy / cut on the paper's page (action); a paste is suspicious, copy and cut are not;
--      fullscreen_exit  left the full screen the exam asked for (only after it had been entered): suspicious;
--      blur             the window lost focus while the page stayed visible: never suspicious;
--      multi_window     split screen / another window over the App (native App): suspicious;
--      screenshot       a screenshot was taken (native App): suspicious;
--      recording        the screen is being recorded or mirrored (native App): suspicious.
--    count: the App folds every repeat of one kind (and action) within five minutes into one row (exam_monitor.dart),
--    so a student writes at most one row per kind per five minutes. at is the device's clock of the first one
--    (reference only); received_at the server's.
--    INTEGER PRIMARY KEY (the rowid) and one unique index: two rows written per signal (the index also serves the
--    per-run reads, whose prefix it is). The client's event id makes a resent batch count once.
CREATE TABLE exam_monitor_signals (
  id           INTEGER PRIMARY KEY,
  activity_id  TEXT NOT NULL REFERENCES activities (id),
  run_no       INTEGER NOT NULL,
  user_id      TEXT NOT NULL REFERENCES users (id),
  kind         TEXT NOT NULL CHECK (kind IN ('clipboard', 'fullscreen_exit', 'blur', 'multi_window', 'screenshot', 'recording')),
  action       TEXT CHECK (action IS NULL OR action IN ('paste', 'copy', 'cut')),
  client_id    TEXT NOT NULL CHECK (length(client_id) BETWEEN 1 AND 80),
  device_id    TEXT CHECK (device_id IS NULL OR length(device_id) <= 64),
  client       TEXT CHECK (client IS NULL OR client IN ('web', 'ios', 'android', 'other')),
  at           INTEGER,
  count        INTEGER NOT NULL DEFAULT 1 CHECK (count BETWEEN 1 AND 1000),
  suspicious   INTEGER NOT NULL DEFAULT 0 CHECK (suspicious IN (0, 1)),
  received_at  INTEGER NOT NULL
);
CREATE UNIQUE INDEX ux_ems_client ON exam_monitor_signals (activity_id, run_no, user_id, client_id);

-- 2) A leave while UniCou's own camera, photo or file picker was open longer than the App lets it hide one (2 min):
--    still a leave, marked so staff know how it began.
ALTER TABLE exam_monitor_events ADD COLUMN picker INTEGER CHECK (picker IS NULL OR picker = 1);

-- 3) The SEB page's browser checks (tab switch, clipboard, context menu, full screen, reported one request each to
--    /seb/browser-events with the User-Agent) are replaced by the monitor: the switch is the exam's `monitor`, the
--    full-screen option its `monitor_fullscreen` (activities.settings_json).
ALTER TABLE seb_settings DROP COLUMN browser_json;
