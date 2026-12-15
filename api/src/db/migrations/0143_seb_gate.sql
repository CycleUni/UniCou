-- SEB gate hardening (docs/05-seb-api.md §2.5–§2.8). Additive: existing exams keep their behaviour (both new settings
-- default to off).
--   strict_nonce   1 = every protected student request must carry a recent nonce under the SEB hash (stateless:
--                  an HMAC of the exam, the student and a 30-second bucket; nothing is stored)
--   ip_allow_json  JSON array of CIDR ranges (IPv4 / IPv6); empty = no network restriction. Request IPs are checked at
--                  request time and never stored.
ALTER TABLE seb_settings ADD COLUMN strict_nonce INTEGER NOT NULL DEFAULT 0;
ALTER TABLE seb_settings ADD COLUMN ip_allow_json TEXT NOT NULL DEFAULT '[]';
