-- Consent to the Terms of Service and Privacy Policy (個資法 §8 notice, store review). One row per accepted version:
-- the version is POLICY.TERMS_VERSION (src/lib/policy.ts), a date string bumped whenever either document changes
-- materially; until a user has a row for the current version, the API answers 403 auth.errTermsRequired except for
-- GET /me, POST /me/terms, DELETE /me and sign-out / re-auth. Rows are kept after account deletion (the user row is
-- anonymised, not removed) as the record of what was accepted and when.
CREATE TABLE user_consents (
  user_id     TEXT NOT NULL REFERENCES users(id),
  version     TEXT NOT NULL CHECK (length(version) BETWEEN 1 AND 32),
  accepted_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, version)
);
