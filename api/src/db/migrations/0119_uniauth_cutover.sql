-- UniAuth cut-over (SDD §22.39). Additive only: safe to apply before the new Worker is deployed.
-- refresh_tokens: with AUTH_BACKEND=uniauth, the UniAuth token version the session family started with, and when UniAuth
-- last answered for it (NULL = a session not checked yet, or local accounts).
ALTER TABLE refresh_tokens ADD COLUMN auth_token_version INTEGER;
ALTER TABLE refresh_tokens ADD COLUMN auth_checked_at INTEGER;
-- courses: the primary teacher deleted their CycleUni account. The course is archived and stays so until a platform
-- admin assigns a new teacher (which clears this).
ALTER TABLE courses ADD COLUMN owner_deleted_at INTEGER;
-- Versions UniAuth announced (consent.changed). A newer one makes everybody accept the terms again; empty with local accounts.
CREATE TABLE uniauth_terms (
  document   TEXT PRIMARY KEY,
  version    TEXT NOT NULL,
  changed_at INTEGER NOT NULL
);
