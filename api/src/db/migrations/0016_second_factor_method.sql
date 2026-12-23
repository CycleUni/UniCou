-- How a session met the admin console's two-step verification (SDD 22.16): 'passkey' = the local passkey step (the only kind
-- until now in local mode), 'sign_in' = the sign-in itself was with something other than a password. The latter counts only
-- when ADMIN_PASSKEY_REQUIRED=1. Expand only: a constant default and a nullable column, no rewrite; the previous release ignores both.
ALTER TABLE session_second_factors ADD COLUMN method TEXT NOT NULL DEFAULT 'passkey';
-- The app's school sign-in through UniAuth: when it was proven with something other than a password, for the session it is traded for.
ALTER TABLE sso_handoffs ADD COLUMN proven_at BIGINT;
