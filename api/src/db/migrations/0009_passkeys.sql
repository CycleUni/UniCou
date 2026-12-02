-- Passkeys as a second factor (SDD §22.16, from UniBooks): WebAuthn credentials, single-use challenges, and which
-- sign-in session (refresh family) has passed the second step and when.
CREATE TABLE user_passkeys (
  id           TEXT PRIMARY KEY,               -- credential id (base64url)
  user_id      TEXT NOT NULL REFERENCES users(id),
  public_key   TEXT NOT NULL,                  -- COSE public key (base64url)
  counter      INTEGER NOT NULL DEFAULT 0,
  transports   TEXT,                           -- JSON array
  name         TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 60),
  created_at   INTEGER NOT NULL,
  last_used_at INTEGER
);
CREATE INDEX ix_passkeys_user ON user_passkeys (user_id);

CREATE TABLE webauthn_challenges (
  id         TEXT PRIMARY KEY,
  user_id    TEXT NOT NULL REFERENCES users(id),
  kind       TEXT NOT NULL CHECK (kind IN ('register', 'verify')),
  challenge  TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);

CREATE TABLE session_second_factors (
  family_id   TEXT PRIMARY KEY,
  user_id     TEXT NOT NULL REFERENCES users(id),
  verified_at INTEGER NOT NULL
);
