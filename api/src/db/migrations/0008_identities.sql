-- Sign-in methods (SDD §22.15): one account, at most one identity per provider — Google, Apple, and one school
-- SSO account. Replaces users.google_id (copied here; the column stays only for rollback and is no longer read).
CREATE TABLE user_identities (
  provider   TEXT NOT NULL CHECK (provider IN ('google', 'apple', 'sso')),
  subject    TEXT NOT NULL CHECK (length(subject) BETWEEN 1 AND 255),
  user_id    TEXT NOT NULL REFERENCES users(id),
  email      TEXT,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (provider, subject)
);
CREATE UNIQUE INDEX ux_identities_user_provider ON user_identities (user_id, provider);
INSERT INTO user_identities (provider, subject, user_id, email, created_at)
  SELECT 'google', google_id, id, email, created_at FROM users WHERE google_id IS NOT NULL;
