SET LOCAL lock_timeout = '5s';
-- The school an administrator's action concerns, so that the school's administrators can read its log (docs/04-admin.md §4).
-- NULL in every row the previous Worker writes. Rows whose target is a school are that school's.
ALTER TABLE audit_events ADD COLUMN school_id TEXT;
UPDATE audit_events SET school_id = target_id WHERE target_type = 'school';
CREATE INDEX ix_audit_school ON audit_events (school_id, created_at DESC, id DESC) WHERE school_id IS NOT NULL;
