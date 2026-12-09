-- One-time sign-in for Safe Exam Browser and Take a Test (docs/05-seb-api.md §4): the student's "open in SEB" makes a
-- row; the link it starts carries a code derived from the row's id, so the student is signed in inside SEB without
-- typing a password. The code is never stored, only the row it was derived from.
--   settings_at  seb_settings.updated_at when it was made: a settings change retires its Config Key
--   config_key   the Config Key of the settings file that carries the code (each one differs by its start URL);
--                NULL for Take a Test, which has no key
--   used_at      when the code was exchanged for a session: a code works once
CREATE TABLE seb_logins (
  id           TEXT PRIMARY KEY NOT NULL,
  activity_id  TEXT NOT NULL,
  user_id      TEXT NOT NULL,
  settings_at  INTEGER NOT NULL,
  config_key   TEXT,
  created_at   INTEGER NOT NULL,
  used_at      INTEGER
);
CREATE INDEX ix_seb_logins_user ON seb_logins (activity_id, user_id, created_at DESC);
