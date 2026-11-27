-- Public play (questions and quick questions): a code / QR to answer without signing in.
-- Off by default. Guests are users rows (so answers keep their user_id FK and display name) marked in
-- `guests`; they belong to one activity, never sign in, and are left out of admin user lists and counts.
ALTER TABLE activities ADD COLUMN public_enabled INTEGER NOT NULL DEFAULT 0 CHECK (public_enabled IN (0, 1));
ALTER TABLE activities ADD COLUMN public_code TEXT CHECK (public_code IS NULL OR length(public_code) = 6);
CREATE UNIQUE INDEX ux_act_public_code ON activities (public_code) WHERE public_code IS NOT NULL;

CREATE TABLE guests (
  id          TEXT PRIMARY KEY NOT NULL REFERENCES users (id),
  activity_id TEXT NOT NULL REFERENCES activities (id),
  token_hash  TEXT NOT NULL UNIQUE,
  created_at  INTEGER NOT NULL
);
CREATE INDEX ix_guests_activity ON guests (activity_id);
