-- SDD §22.46: deleting an account used to leave its passkeys and a few other sign-in rows behind. Remove what is
-- already there; services/accounts/deletion.ts removes them from now on.
DELETE FROM user_passkeys WHERE user_id IN (SELECT id FROM users WHERE deleted_at IS NOT NULL);
DELETE FROM webauthn_challenges WHERE user_id IN (SELECT id FROM users WHERE deleted_at IS NOT NULL);
DELETE FROM session_second_factors WHERE user_id IN (SELECT id FROM users WHERE deleted_at IS NOT NULL);
DELETE FROM sso_handoffs WHERE user_id IN (SELECT id FROM users WHERE deleted_at IS NOT NULL);
DELETE FROM export_layouts WHERE user_id IN (SELECT id FROM users WHERE deleted_at IS NOT NULL);
