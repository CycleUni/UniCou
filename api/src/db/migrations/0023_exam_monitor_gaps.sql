-- Whether an exam's monitoring data is complete (SDD §22.28). One row per student and run: when the first and the newest
-- report arrived, how long none came while the paper could be written on (gaps over 3 minutes, by the server's clock),
-- whether this App sends a beat every minute (beats), and the first hand-in, where the counting stops.
-- CASCADE: the previous release's course purge does not name this table, and must still work after a rollback.
CREATE TABLE exam_monitor_beats (
  activity_id   TEXT NOT NULL REFERENCES activities (id) ON DELETE CASCADE,
  run_no        BIGINT NOT NULL,
  user_id       TEXT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  first_seen_at BIGINT,
  last_seen_at  BIGINT,
  gap_ms        BIGINT NOT NULL DEFAULT 0 CHECK (gap_ms >= 0),
  beats         BIGINT NOT NULL DEFAULT 0 CHECK (beats IN (0, 1)),
  handed_in_at  BIGINT,
  PRIMARY KEY (activity_id, run_no, user_id)
);
-- Lengths of signals, a paste of text copied on the paper itself, and what happened after the hand-in (1, else null).
-- ended_by: a leave ended without its own report, by the same device opening the paper again or by another device.
-- Expand only: a new table, nullable columns and wider CHECKs, which the previous release neither reads nor breaks on.
ALTER TABLE exam_monitor_events ADD COLUMN after_submit BIGINT CHECK (after_submit IS NULL OR after_submit = 1);
ALTER TABLE exam_monitor_events ADD COLUMN ended_by TEXT CHECK (ended_by IS NULL OR ended_by IN ('open', 'device'));
ALTER TABLE exam_monitor_signals ADD COLUMN duration_ms BIGINT CHECK (duration_ms IS NULL OR duration_ms >= 0);
ALTER TABLE exam_monitor_signals ADD COLUMN internal BIGINT CHECK (internal IS NULL OR internal = 1);
ALTER TABLE exam_monitor_signals ADD COLUMN after_submit BIGINT CHECK (after_submit IS NULL OR after_submit = 1);
ALTER TABLE exam_monitor_signals DROP CONSTRAINT exam_monitor_signals_kind_check;
ALTER TABLE exam_monitor_signals ADD CONSTRAINT exam_monitor_signals_kind_check
  CHECK (kind IN ('clipboard', 'fullscreen_exit', 'no_fullscreen', 'picker', 'blur', 'multi_window', 'screenshot', 'recording'));
ALTER TABLE exam_monitor_signals DROP CONSTRAINT exam_monitor_signals_action_check;
ALTER TABLE exam_monitor_signals ADD CONSTRAINT exam_monitor_signals_action_check
  CHECK (action IS NULL OR action IN ('paste', 'copy', 'cut', 'unsupported'));
