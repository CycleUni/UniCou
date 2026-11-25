-- UniCou migration 0020 — admin scope (docs/04-admin.md §4.1).
-- 'platform' = site owner / ops (full admin); 'school' = school staff (no role grants, no audit log, cannot touch admin accounts).
-- Only meaningful when users.role = 'admin'. Added as a column instead of a new users.role value because
-- changing that CHECK would require rebuilding `users`, whose implicit DELETE would cascade into child tables.
ALTER TABLE users ADD COLUMN admin_scope TEXT NOT NULL DEFAULT 'platform' CHECK (admin_scope IN ('platform', 'school'));
