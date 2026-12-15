-- Safe Exam Browser / Take a Test sign-in hardening (docs/05-seb-api.md §4.1–§4.3). Additive only: safe to apply before
-- the new Worker is deployed.
-- An exam-only session: a refresh family started by a sign-in code is good for this one activity (its own calls, its
-- course's header and live channel) and ends with the student's time on it. NULL = an ordinary session.
ALTER TABLE refresh_tokens ADD COLUMN exam_activity_id TEXT;

-- A short code a student types inside the exam browser when the settings file carries no code (both keys must match)
-- or the code has run out. Only its keyed hash is kept; NULL = a code carried by a launch.
ALTER TABLE seb_logins ADD COLUMN short_hash TEXT;
CREATE INDEX ix_seb_logins_short ON seb_logins (activity_id, short_hash) WHERE short_hash IS NOT NULL;

-- The class-wide Config Key of the settings a student's file was made from (§2.5): the gate accepts the file's own key
-- while the exam's file content stays the same, so a save that changes nothing in the file (network, nonce, proctor
-- password, saving again) does not lock out running students. NULL until the file is fetched.
ALTER TABLE seb_logins ADD COLUMN settings_key TEXT;
-- When the file carrying the code was fetched: the code's SEB_LOGIN_TTL counts from here (from created_at for a code
-- no file carries). Written by the same UPDATE that records the file's key, so it costs no extra write.
ALTER TABLE seb_logins ADD COLUMN fetched_at INTEGER;
