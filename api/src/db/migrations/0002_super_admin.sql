-- A top admin tier above 'platform': only a super admin grants or takes back platform / super admin and changes the
-- platform settings (docs/04-admin.md §2).
ALTER TABLE users DROP CONSTRAINT users_admin_scope_check;
ALTER TABLE users ADD CONSTRAINT users_admin_scope_check CHECK (admin_scope IN ('super', 'platform', 'school'));
