-- Safe Exam Browser / Take a Test sign-in hardening (docs/05-seb-api.md §4.1–§4.3). Additive only: safe to apply before
-- the new Worker is deployed.
-- An exam-only session: a refresh family started by a sign-in code is good for this one activity (its own calls, its
-- course's header and live channel) and ends with the student's time on it. NULL = an ordinary session.
ALTER TABLE refresh_tokens ADD COLUMN exam_activity_id TEXT;

-- A short code a student types inside the exam browser when the settings file carries no code (both keys must match)
-- or the code has run out. Only its keyed hash is kept; NULL = a code carried by a launch.
ALTER TABLE seb_logins ADD COLUMN short_hash TEXT;
CREATE INDEX ix_seb_logins_short ON seb_logins (activity_id, short_hash);
