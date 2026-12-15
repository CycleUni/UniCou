-- Optional proctor password per exam (docs/05-seb-api.md §5): when set, every generated `.seb` is password-encrypted
-- (`pswd`) with it, so the student's SEB asks for it on site. Kept sealed (AES-256-GCM under SECRET_KEY, like a
-- school's SSO secret), never returned to clients. Additive only: safe to apply before the new Worker is deployed.
ALTER TABLE seb_settings ADD COLUMN proctor_password_sealed TEXT;
