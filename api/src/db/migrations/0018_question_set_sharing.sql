-- Sharing a personal question set by link (SDD §22.82). share_token is the secret in the link; NULL = not shared, and a new
-- link replaces it, so the old one stops working at once. It is kept as it is, not hashed: the owner opens the same link and
-- QR code again later, and it unlocks nothing but the questions of its own row. shared_at says when it was last turned on
-- and stays after turning off, so a set somebody saw can still be reported.
-- Expand only: nullable columns and a wider CHECK, which the previous release neither reads nor breaks on.
ALTER TABLE question_sets ADD COLUMN share_token TEXT;
ALTER TABLE question_sets ADD COLUMN shared_at TIMESTAMPTZ;
CREATE UNIQUE INDEX ux_question_sets_share ON question_sets (share_token) WHERE share_token IS NOT NULL;
-- Reports of a shared set (SDD §22.63): whose it was, and its text at that moment (the owner can edit or delete the set afterwards).
ALTER TABLE content_reports DROP CONSTRAINT content_reports_kind_check;
ALTER TABLE content_reports ADD CONSTRAINT content_reports_kind_check CHECK (kind IN ('reply', 'question', 'user', 'question_set'));
ALTER TABLE content_reports ADD COLUMN owner_id TEXT;
ALTER TABLE content_reports ADD COLUMN snapshot TEXT;
