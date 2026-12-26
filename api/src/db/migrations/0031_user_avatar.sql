-- The picture of the person's CycleUni account, copied from UniAuth like the name (services/accounts/uniauth.ts). NULL = none.
-- Expand only: a constant default needs no rewrite, and the previous release ignores both columns.
ALTER TABLE users ADD COLUMN avatar_url TEXT;
-- Who sees it, also chosen in UniAuth: nobody but its owner until the first copy arrives.
ALTER TABLE users ADD COLUMN avatar_visibility TEXT NOT NULL DEFAULT 'self' CHECK (avatar_visibility IN ('self', 'friends', 'everyone'));
