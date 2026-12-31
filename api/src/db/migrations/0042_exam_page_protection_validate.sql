-- Checks the rows from before 0041 against the two exam_monitor_signals CHECKs. A file of its own: a transaction keeps its locks
-- to the end, and this scan needs only SHARE UPDATE EXCLUSIVE, so reads and writes of signals go on meanwhile. Changes nothing
-- any release reads.
ALTER TABLE exam_monitor_signals VALIDATE CONSTRAINT exam_monitor_signals_kind_check;
ALTER TABLE exam_monitor_signals VALIDATE CONSTRAINT exam_monitor_signals_action_check;
