-- Exam proctoring log (T-EXAM-09 作答監控, S-EXAM-03 離開畫面偵測回報; D-07; SDD §22.28).
-- Kept after the exam closes so staff can still review it next to the exam statistics; recorded only, nothing
-- is ever acted on automatically.
--   device       a device opened the paper (device_id; not shown in the feed, only counted);
--   leave        the student left the paper and came back: left_at / returned_at are the client's clock
--                (reference only), duration_ms their difference (clamped), suspicious when > 5 s (D-07);
--   multi_device a second (third, …) device opened the same paper (device_count at that moment).
-- received_at is the server's clock and is what lists are ordered by. client_id is the client's own event id,
-- so a retried batch is stored once (ux_eme_client).
CREATE TABLE exam_monitor_events (
  id           TEXT PRIMARY KEY NOT NULL,
  activity_id  TEXT NOT NULL REFERENCES activities (id),
  run_no       INTEGER NOT NULL,
  user_id      TEXT NOT NULL REFERENCES users (id),
  kind         TEXT NOT NULL CHECK (kind IN ('device', 'leave', 'multi_device')),
  client_id    TEXT NOT NULL CHECK (length(client_id) BETWEEN 1 AND 80),
  device_id    TEXT CHECK (device_id IS NULL OR length(device_id) <= 64),
  client       TEXT CHECK (client IS NULL OR client IN ('web', 'ios', 'android', 'other')),
  left_at      INTEGER,
  returned_at  INTEGER,
  duration_ms  INTEGER CHECK (duration_ms IS NULL OR duration_ms >= 0),
  device_count INTEGER,
  suspicious   INTEGER NOT NULL DEFAULT 0 CHECK (suspicious IN (0, 1)),
  received_at  INTEGER NOT NULL
);
CREATE UNIQUE INDEX ux_eme_client ON exam_monitor_events (activity_id, run_no, user_id, client_id);
CREATE INDEX ix_eme_activity ON exam_monitor_events (activity_id, run_no, received_at);
