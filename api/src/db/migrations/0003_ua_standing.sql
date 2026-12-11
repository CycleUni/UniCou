-- Standing mirror (UniAuth docs/11-standing-sync.md §3.3): what UniAuth says about a person, kept on the users row so a
-- request never asks UniAuth. Every ua_* time is epoch milliseconds. Columns are only added: the existing is_active / is_banned
-- / role / admin_scope / school_id stay UniCou's own (local bans, and the staff fields while AUTH_BACKEND=local).
ALTER TABLE users ADD COLUMN ua_version INTEGER;          -- NULL = never synced; the gate: a snapshot applies only when its version is higher
ALTER TABLE users ADD COLUMN ua_checked_at INTEGER;       -- last successful RPC answer (an event never sets it: it cannot prove nothing was missed)
ALTER TABLE users ADD COLUMN ua_status TEXT;              -- 'ok' | 'locked' | 'deleted'
ALTER TABLE users ADD COLUMN ua_restricted_until INTEGER; -- locked with an end: when (read against the local clock); NULL = no end (or not locked)
ALTER TABLE users ADD COLUMN ua_restriction TEXT;         -- JSON {kind, reasonCode, publicNote, expiresAt, appealUrl}: what the person may be told
ALTER TABLE users ADD COLUMN ua_staff TEXT;               -- JSON {roles, permissions, dormant}: this product's staff roles only
ALTER TABLE users ADD COLUMN ua_terms TEXT;               -- JSON {cycleuni: "3" | null, unicou: "2" | null}: versions the person holds
ALTER TABLE users ADD COLUMN ua_token_version INTEGER;    -- UniAuth's tokenVersion (only goes up). Not users.token_version: that one is UniCou's own session counter.

-- Platform-wide values (one row per key; today only 'terms': the current version and publishedAt of each document).
CREATE TABLE ua_state (
  key        TEXT PRIMARY KEY NOT NULL,
  value      TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
