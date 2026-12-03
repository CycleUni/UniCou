-- Usernames and timetable privacy (SDD §22.13). The friend code is replaced by a username people share as a
-- link (https://<site>/@username) and by a short-lived friend pass (QR, nothing stored): the code column goes.
-- Usernames are stored lowercase (3–20 of a–z, 0–9, `_`, `.`; the full rules are enforced by the API), so the
-- unique index is case-insensitive in effect. NULL until the user picks one; nothing is backfilled.
DROP INDEX IF EXISTS ux_users_friend_code;
ALTER TABLE users DROP COLUMN friend_code;
ALTER TABLE users ADD COLUMN username TEXT
  CHECK (username IS NULL OR (length(username) BETWEEN 3 AND 20 AND username = lower(username)));
CREATE UNIQUE INDEX ux_users_username ON users (username) WHERE username IS NOT NULL;
-- Who sees the user's week timetable: only themselves, accepted friends (default), or anyone with the link.
ALTER TABLE users ADD COLUMN timetable_visibility TEXT NOT NULL DEFAULT 'friends'
  CHECK (timetable_visibility IN ('private', 'friends', 'public'));
-- Whether anyone may send a request by username; a friend pass shown in person works either way.
ALTER TABLE users ADD COLUMN friend_requests_open INTEGER NOT NULL DEFAULT 1 CHECK (friend_requests_open IN (0, 1));
