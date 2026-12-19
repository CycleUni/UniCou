-- contract: the old Worker reads calendar_feeds.token; this is accepted because the migration runs just before the deploy and only calendar-feed fetches and the feed settings page fail in that short window (no data is lost, and the subscribed URLs keep working after it).
-- The calendar feed token is a bearer secret in the subscription URL: keep only its SHA-256 (hex of the UTF-8 token, what
-- lib/crypto sha256Hex gives). Existing rows are hashed in place, so subscribed URLs keep working; the link itself is
-- shown once, when the feed is turned on or reset.
ALTER TABLE calendar_feeds ADD COLUMN token_hash TEXT;
UPDATE calendar_feeds SET token_hash = encode(sha256(convert_to(token, 'UTF8')), 'hex');
ALTER TABLE calendar_feeds ALTER COLUMN token_hash SET NOT NULL;
ALTER TABLE calendar_feeds ADD CONSTRAINT calendar_feeds_token_hash_check CHECK (length(token_hash) = 64);
DROP INDEX ux_calendar_feeds_token;
ALTER TABLE calendar_feeds DROP COLUMN token;
CREATE UNIQUE INDEX ux_calendar_feeds_token_hash ON calendar_feeds (token_hash);
