-- Exam anti-cheat setting and proctoring dashboard (T-EXAM-11 防作弊設定, T-EXAM-12 作答監控儀表板; SDD §22.30).
-- 1) Device type of a device that opened the paper, as families only (never the user agent itself):
--      os       the platform family the client reported (web: parsed from the browser on the device itself);
--      browser  the browser family (web only; NULL in the iOS / Android App).
ALTER TABLE exam_monitor_events ADD COLUMN os TEXT
  CHECK (os IS NULL OR os IN ('windows', 'macos', 'linux', 'chromeos', 'ios', 'android', 'other'));
ALTER TABLE exam_monitor_events ADD COLUMN browser TEXT
  CHECK (browser IS NULL OR browser IN ('chrome', 'edge', 'firefox', 'safari', 'opera', 'samsung', 'other'));
-- 2) A second device on the same paper is a suspicious event too (可疑動態 = suspicious leaves + multi-device).
UPDATE exam_monitor_events SET suspicious = 1 WHERE kind = 'multi_device';
-- 3) Proctoring is now a per-exam setting, off by default ($.monitor in activities.settings_json). Exams that
--    already recorded events were proctored under the old always-on rule: keep them on so their log stays reachable.
UPDATE activities
SET settings_json = json_set(COALESCE(settings_json, '{}'), '$.monitor', json('true'))
WHERE kind = 'exam' AND id IN (SELECT DISTINCT activity_id FROM exam_monitor_events);
