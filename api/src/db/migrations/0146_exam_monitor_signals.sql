-- Exam proctoring signals (SDD §22.28 / §22.30): the browser checks of the SEB page's "standard" level are now part of
-- the exam monitor (T-EXAM-09), behind its one switch and its one notice. Additive only: safe to apply before the new
-- Worker is deployed.
--
-- 1) Signals that are not a leave. exam_monitor_events.kind has a CHECK constraint (0005) that SQLite cannot change
--    without rebuilding the table, so they get a table of their own; the monitor reads both.
--      clipboard        paste / copy / cut in an answer field (action); a paste is suspicious, copy and cut are not;
--      fullscreen_exit  left the full screen the exam asked for (only after it had been entered): suspicious;
--      blur             the window lost focus while the page stayed visible: never suspicious;
--      multi_window     split screen / another window over the App (native App): suspicious;
--      screenshot       a screenshot was taken (native App): suspicious;
--      recording        the screen is being recorded or mirrored (native App): suspicious.
--    count: the App folds repeats of one kind (and action) within a few seconds into one row, so a burst of copies is
--    one write. at is the device's clock of the first one (reference only); received_at the server's.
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

-- 3) Exams whose SEB page had the browser checks on now have the monitor on (they recorded leaving the page before),
--    and keep "leaving full screen" as the monitor's full-screen option. seb_settings.browser_json stays as it was for
--    clients that still read it.
UPDATE activities
SET settings_json = json_set(
  COALESCE(settings_json, '{}'),
  '$.monitor', json('true'),
  '$.monitor_fullscreen', json(CASE WHEN (
    SELECT json_extract(s.browser_json, '$.fullscreen') FROM seb_settings s WHERE s.activity_id = activities.id
  ) = 1 THEN 'true' ELSE 'false' END)
)
WHERE kind = 'exam'
  AND id IN (SELECT activity_id FROM seb_settings WHERE json_extract(browser_json, '$.enabled') = 1);

-- 4) The old per-event browser reports kept the full User-Agent, which the monitor promises never leaves the device.
UPDATE seb_events SET user_agent = NULL WHERE reason LIKE 'browser.%';
