-- The newest UniAuth standing.version applied from a queue event (account.locked / account.deleted): an event is applied
-- only when its version is larger, so a repeated or late one does nothing. NULL = no versioned event seen yet.
-- Expand only: nullable, no default, no rewrite; the previous release ignores the column.
ALTER TABLE users ADD COLUMN uniauth_standing_version BIGINT;
