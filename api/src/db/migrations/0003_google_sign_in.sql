-- Google sign-in (like UniBooks' users.google_id): the linked Google account's `sub`, one per user.
-- NULL = not linked. Accounts created by Google sign-in have no password (password_hash NULL) until the
-- user sets one through "forgot password".
ALTER TABLE users ADD COLUMN google_id TEXT CHECK (google_id IS NULL OR length(google_id) BETWEEN 1 AND 255);
CREATE UNIQUE INDEX ux_users_google_id ON users (google_id) WHERE google_id IS NOT NULL;
