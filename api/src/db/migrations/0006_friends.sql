-- Friends (timetable sharing, SDD §22.13): a personal friend code to hand out, and one row per pair of users.
-- A pair is stored once, lower id first; `requested_by` says who asked. Accepted friends see each other's week.
ALTER TABLE users ADD COLUMN friend_code TEXT CHECK (friend_code IS NULL OR length(friend_code) = 8);
CREATE UNIQUE INDEX ux_users_friend_code ON users (friend_code) WHERE friend_code IS NOT NULL;

CREATE TABLE friendships (
  user_lo      TEXT NOT NULL REFERENCES users(id),
  user_hi      TEXT NOT NULL REFERENCES users(id),
  requested_by TEXT NOT NULL REFERENCES users(id),
  status       TEXT NOT NULL CHECK (status IN ('pending', 'accepted')),
  created_at   INTEGER NOT NULL,
  accepted_at  INTEGER,
  PRIMARY KEY (user_lo, user_hi),
  CHECK (user_lo < user_hi),
  CHECK (requested_by IN (user_lo, user_hi))
);
CREATE INDEX ix_friendships_hi ON friendships (user_hi);
