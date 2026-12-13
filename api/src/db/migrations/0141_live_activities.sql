-- 鎖定畫面的「題目開放中」（iOS 即時動態 / Android Live Update）試做。Additive only: safe to apply before the new
-- Worker is deployed. One row per device that is showing one run of an activity, so closing the question can end it
-- there; the row goes when the question closes or the student answers. Gone with the device token (cascade).
CREATE TABLE live_activity_devices (
  device_token TEXT NOT NULL REFERENCES device_tokens (token) ON DELETE CASCADE,
  activity_id  TEXT NOT NULL,
  run_no       INTEGER NOT NULL,
  user_id      TEXT NOT NULL,
  -- iOS: the Live Activity's own ActivityKit push token (FCM sends to it with apns.live_activity_token). NULL on Android.
  apns_token   TEXT,
  created_at   INTEGER NOT NULL,
  PRIMARY KEY (device_token, activity_id)
);
CREATE INDEX ix_live_activity_devices_activity ON live_activity_devices (activity_id, run_no);
