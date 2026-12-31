SET LOCAL lock_timeout = '5s';
-- GET /public/next (services/public/public.ts) reads the newest open guest question of a course.
-- Expand only: an index, which the previous release neither needs nor notices.
CREATE INDEX ix_act_public_open ON activities (course_id, opened_at DESC) WHERE public_enabled = 1 AND deleted_at IS NULL AND status = 'open';
-- An answer given as a guest counts in no statistic or grade, also once an account claimed it (SDD §22.115). A constant
-- default: no table rewrite; the previous release neither writes nor reads the column.
ALTER TABLE responses ADD COLUMN from_guest BIGINT NOT NULL DEFAULT 0;
UPDATE responses r SET from_guest = 1 FROM guests g WHERE g.id = r.user_id;
