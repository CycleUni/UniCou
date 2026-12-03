-- E-mail is no longer sent (no activation links). A roster / TA invitation pre-creates an unactivated account that
-- the invitee claims by signing in with Google or Apple under the same verified address; it expires
-- (POLICY.INVITE_TTL, 14 days, extended by each re-invite) and the hourly cleanup job then deletes the account
-- with its enrolments. Accounts already waiting for activation get the same 14 days from now.
-- Public-play guests are users rows too but never activate: they are left alone.
ALTER TABLE users ADD COLUMN invite_expires_at INTEGER;
UPDATE users
   SET invite_expires_at = CAST(unixepoch('now') AS INTEGER) * 1000 + 14 * 86400000
 WHERE activated_at IS NULL AND deleted_at IS NULL AND id NOT IN (SELECT id FROM guests);
CREATE INDEX ix_users_invite_expiry ON users (invite_expires_at) WHERE invite_expires_at IS NOT NULL;
