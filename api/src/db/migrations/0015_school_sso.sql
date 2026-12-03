-- School sign-in and course-roster sync (SDD §22.20): the school's own account system (校務系統) as an OAuth 2.0 /
-- OpenID Connect provider, and the term's enrolments pulled from it (a file the school admin uploads, or the school's
-- API) into school-managed courses.

-- 1) A new sign-in provider, 'school': the account at a school's identity provider. Subject = "<school_id>:<sub>".
--    SQLite cannot widen a CHECK, so the table is rebuilt (nothing references it).
CREATE TABLE user_identities_new (
  provider   TEXT NOT NULL CHECK (provider IN ('google', 'apple', 'sso', 'school')),
  subject    TEXT NOT NULL CHECK (length(subject) BETWEEN 1 AND 255),
  user_id    TEXT NOT NULL REFERENCES users(id),
  email      TEXT,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (provider, subject)
);
INSERT INTO user_identities_new (provider, subject, user_id, email, created_at)
  SELECT provider, subject, user_id, email, created_at FROM user_identities;
DROP TABLE user_identities;
ALTER TABLE user_identities_new RENAME TO user_identities;
CREATE UNIQUE INDEX ux_identities_user_provider ON user_identities (user_id, provider);

-- 2) One identity provider per school, set by a platform admin. The client secret is sealed (AES-GCM, key derived
--    from SECRET_KEY), never returned by the API. email_domains: addresses the provider is authoritative for; only
--    those may sign into (or claim) an existing account by e-mail.
CREATE TABLE school_sso (
  school_id              TEXT PRIMARY KEY NOT NULL REFERENCES schools(id),
  enabled                INTEGER NOT NULL DEFAULT 0 CHECK (enabled IN (0, 1)),
  button_label           TEXT CHECK (button_label IS NULL OR length(button_label) BETWEEN 1 AND 40),
  issuer                 TEXT,
  authorization_endpoint TEXT NOT NULL,
  token_endpoint         TEXT NOT NULL,
  userinfo_endpoint      TEXT,
  jwks_uri               TEXT,
  client_id              TEXT NOT NULL,
  client_secret_sealed   TEXT,
  scopes                 TEXT NOT NULL DEFAULT 'openid email profile',
  claims_json            TEXT NOT NULL DEFAULT '{}',
  email_domains_json     TEXT NOT NULL DEFAULT '[]',
  updated_at             INTEGER NOT NULL,
  updated_by             TEXT
);

-- 3) An authorisation in flight: created by /auth/sso/{school}/start, consumed once by the callback. The browser that
--    started it holds the binding (a cookie, or the native app's PKCE verifier); only hashes are stored.
CREATE TABLE sso_flows (
  state_hash     TEXT PRIMARY KEY NOT NULL,
  school_id      TEXT NOT NULL,
  nonce          TEXT NOT NULL,
  code_verifier  TEXT NOT NULL,
  client         TEXT NOT NULL CHECK (client IN ('web', 'native')),
  binding_hash   TEXT NOT NULL,
  return_to      TEXT,
  expires_at     INTEGER NOT NULL,
  consumed_at    INTEGER,
  created_at     INTEGER NOT NULL
);
CREATE INDEX ix_sso_flows_expiry ON sso_flows (expires_at);

-- Native sign-in hand-off: the callback redirects to the app with a one-time code, exchanged with the app's verifier.
CREATE TABLE sso_handoffs (
  code_hash      TEXT PRIMARY KEY NOT NULL,
  user_id        TEXT NOT NULL REFERENCES users(id),
  binding_hash   TEXT NOT NULL,
  created        INTEGER NOT NULL DEFAULT 0 CHECK (created IN (0, 1)),
  expires_at     INTEGER NOT NULL,
  consumed_at    INTEGER,
  created_at     INTEGER NOT NULL
);
CREATE INDEX ix_sso_handoffs_expiry ON sso_handoffs (expires_at);

-- 4) School-managed courses: one per (school, external_key), the key being "<term>|<course code>" from the school.
ALTER TABLE courses ADD COLUMN school_id TEXT REFERENCES schools(id);
ALTER TABLE courses ADD COLUMN external_key TEXT CHECK (external_key IS NULL OR length(external_key) BETWEEN 1 AND 120);
CREATE UNIQUE INDEX ux_courses_school_key ON courses (school_id, external_key) WHERE external_key IS NOT NULL;

-- The school's enrolment API (optional), polled by the roster-sync job. Token sealed like the SSO client secret.
CREATE TABLE school_roster_sources (
  school_id     TEXT PRIMARY KEY NOT NULL REFERENCES schools(id),
  enabled       INTEGER NOT NULL DEFAULT 0 CHECK (enabled IN (0, 1)),
  url           TEXT NOT NULL,
  token_sealed  TEXT,
  term          TEXT NOT NULL CHECK (length(term) BETWEEN 1 AND 20),
  -- A sync in progress: the next page to fetch (NULL = start over at the next run).
  cursor        TEXT,
  last_run_at   INTEGER,
  updated_at    INTEGER NOT NULL,
  updated_by    TEXT
);

-- Every sync run (upload or API): what changed, for the admin console and the audit trail.
CREATE TABLE school_roster_syncs (
  id            TEXT PRIMARY KEY NOT NULL,
  school_id     TEXT NOT NULL REFERENCES schools(id),
  source        TEXT NOT NULL CHECK (source IN ('upload', 'api')),
  term          TEXT NOT NULL,
  status        TEXT NOT NULL CHECK (status IN ('done', 'failed')),
  summary_json  TEXT NOT NULL,
  created_by    TEXT,
  created_at    INTEGER NOT NULL
);
CREATE INDEX ix_roster_syncs_school ON school_roster_syncs (school_id, created_at);
