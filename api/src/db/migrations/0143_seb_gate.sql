-- SEB gate hardening (docs/05-seb-api.md §2.5–§2.8). Additive: existing exams keep their behaviour (both new settings
-- default to off).
--   strict_nonce   1 = every protected student request must carry a fresh one-time nonce under the SEB hash
--   ip_allow_json  JSON array of CIDR ranges (IPv4 / IPv6); empty = no network restriction. Request IPs are checked at
--                  request time and never stored.
ALTER TABLE seb_settings ADD COLUMN strict_nonce INTEGER NOT NULL DEFAULT 0;
ALTER TABLE seb_settings ADD COLUMN ip_allow_json TEXT NOT NULL DEFAULT '[]';

-- One-time nonces for strict_nonce exams: issued to one student for one activity, valid a few minutes, used once.
CREATE TABLE seb_nonces (
  id          TEXT PRIMARY KEY NOT NULL,
  activity_id TEXT NOT NULL,
  user_id     TEXT NOT NULL,
  expires_at  INTEGER NOT NULL,
  used_at     INTEGER
);
CREATE INDEX ix_seb_nonces_user ON seb_nonces (activity_id, user_id, expires_at);
