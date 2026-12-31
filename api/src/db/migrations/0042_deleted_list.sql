SET LOCAL lock_timeout = '5s';
-- "Recently deleted" (services/courses/deleted.ts) reads what was deleted by course; these course indexes hold live rows only.
CREATE INDEX ix_act_deleted ON activities (course_id, deleted_at DESC) WHERE deleted_at IS NOT NULL;
CREATE INDEX ix_ann_deleted ON announcements (course_id, deleted_at DESC) WHERE deleted_at IS NOT NULL;
CREATE INDEX ix_dt_deleted ON discussion_topics (course_id, deleted_at DESC) WHERE deleted_at IS NOT NULL;
CREATE INDEX ix_dr_deleted ON discussion_replies (topic_id, deleted_at DESC) WHERE deleted_at IS NOT NULL;
