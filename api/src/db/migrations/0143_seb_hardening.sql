-- SEB hardening (docs/05-seb-api.md §2.5–§2.8, §4.1–§4.3, §5.2).

-- Per exam:
--   strict_nonce             1 = every protected student request must carry a recent nonce under the SEB hash
--                            (stateless: an HMAC of the exam, the student and a 30-second bucket; nothing is stored)
--   ip_allow_json            JSON array of CIDR ranges (IPv4 / IPv6); empty = no network restriction. Request IPs are
--                            checked at request time and never stored.
--   proctor_password_sealed  the proctor password every generated `.seb` is encrypted with (`pswd`), sealed with
--                            AES-256-GCM under SECRET_KEY like a school's SSO secret and never returned to clients;
--                            NULL = the files are not encrypted.
ALTER TABLE seb_settings ADD COLUMN strict_nonce INTEGER NOT NULL DEFAULT 0;
ALTER TABLE seb_settings ADD COLUMN ip_allow_json TEXT NOT NULL DEFAULT '[]';
ALTER TABLE seb_settings ADD COLUMN proctor_password_sealed TEXT;

-- An exam-only session: a refresh family started by a sign-in code is good for this one activity (its own calls, its
-- course's header and live channel) and ends with the student's time on it. NULL = an ordinary session.
ALTER TABLE refresh_tokens ADD COLUMN exam_activity_id TEXT;

-- Sign-in codes (seb_logins):
--   short_hash    a short code a student types inside the exam browser when the settings file carries no code (both
--                 keys must match) or the code has run out; only its keyed hash is kept. NULL = a code carried by a
--                 launch's start URL.
--   settings_key  the class-wide Config Key of the settings the student's file was made from (§2.5): the gate accepts
--                 the file's own key (config_key) while the exam's file content stays the same. Set with config_key
--                 when SEB fetches the file; NULL before that and for a code no file carries.
--   fetched_at    when that file was fetched: the code's SEB_LOGIN_TTL counts from here (from created_at for a code no
--                 file carries). Written by the same UPDATE as the keys.
-- settings_at is replaced by settings_key: a save that leaves the file's content as it was keeps students' files.
ALTER TABLE seb_logins ADD COLUMN short_hash TEXT;
ALTER TABLE seb_logins ADD COLUMN settings_key TEXT;
ALTER TABLE seb_logins ADD COLUMN fetched_at INTEGER;
ALTER TABLE seb_logins DROP COLUMN settings_at;
CREATE INDEX ix_seb_logins_short ON seb_logins (activity_id, short_hash) WHERE short_hash IS NOT NULL;
