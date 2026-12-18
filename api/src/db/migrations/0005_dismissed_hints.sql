-- Tips and notices a user has closed (e.g. the new-teacher guide): kept on the account, so signing in again or
-- using another device does not show them again. A JSON array of short keys; NULL = none.
ALTER TABLE users ADD COLUMN dismissed_hints_json TEXT;
