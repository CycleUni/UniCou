-- Personal calendar subscription (C-FBK-03 ICS 訂閱; SDD §22.29). One feed per user at most: a row means the feed
-- is on; deleting the row turns it off. `token` is the unguessable secret in the subscription URL
-- (GET /api/v1/calendar/{token}.ics): 32 random bytes, base64url (43 characters), nothing else in it. It is kept
-- readable (like a calendar provider's "secret address") so the owner can copy the link again; resetting replaces it
-- and the old link stops working at once. include_assignments adds assignment due dates to the feed.
-- last_fetched_at is when a calendar app last read the feed (shown to the owner; written at most every 10 minutes).
CREATE TABLE calendar_feeds (
  user_id             TEXT PRIMARY KEY NOT NULL REFERENCES users (id),
  token               TEXT NOT NULL CHECK (length(token) = 43),
  include_assignments INTEGER NOT NULL DEFAULT 0 CHECK (include_assignments IN (0, 1)),
  created_at          INTEGER NOT NULL,
  updated_at          INTEGER NOT NULL,
  last_fetched_at     INTEGER
);
CREATE UNIQUE INDEX ux_calendar_feeds_token ON calendar_feeds (token);
