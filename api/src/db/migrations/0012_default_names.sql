-- Markers for system default labels, so they render in the viewer's locale instead of the creator's
-- (src/lib/defaultNames.ts). activities.title_kind: 'untitled' | 'untitled_peer' | 'quick', with the
-- quick question's HH:MM stamp in title_arg. groups.default_number: the number of a default group
-- name. users.display_name_kind: 'guest' | 'deleted'. The stored title / name / display_name keeps
-- the Chinese canonical text (NOT NULL; exports, notifications and the live channel read it raw).
-- No backfill: a stored default-looking string cannot be told apart from a user who chose that exact
-- text, so existing rows keep showing as stored and only new defaults are marked.
-- Expand only: nullable, no default, no rewrite; the previous release ignores the columns. The new
-- columns land last in each table; positional INSERT ... SELECT lists supply them at the end.
ALTER TABLE activities ADD COLUMN title_kind TEXT;
ALTER TABLE activities ADD COLUMN title_arg TEXT;
ALTER TABLE groups ADD COLUMN default_number BIGINT;
ALTER TABLE users ADD COLUMN display_name_kind TEXT;
