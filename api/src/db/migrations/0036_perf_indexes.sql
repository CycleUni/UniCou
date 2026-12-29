SET LOCAL lock_timeout = '5s';
-- Hot query indexes (course activity feed, class sessions, exam monitor signals, in-progress papers,
-- active exam refresh tokens, question-set clearing cron, orphan file sweep, content reports by owner).
CREATE INDEX IF NOT EXISTS ix_act_course_created ON activities (course_id, created_at DESC, id DESC) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS ix_act_class_session ON activities (class_session_id) WHERE class_session_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS ix_ems_activity_received ON exam_monitor_signals (activity_id, run_no, received_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS ix_sub_in_progress ON submissions (user_id, activity_id) WHERE status = 'in_progress';
CREATE INDEX IF NOT EXISTS ix_rt_exam_active ON refresh_tokens (user_id, exam_activity_id) WHERE exam_activity_id IS NOT NULL AND revoked_at IS NULL;
CREATE INDEX IF NOT EXISTS ix_qs_clear_notified ON question_sets (clear_notified_at) WHERE clear_notified_at IS NOT NULL;
CREATE INDEX IF NOT EXISTS ix_qs_last_viewed ON question_sets (last_viewed_at) WHERE clear_notified_at IS NULL;
CREATE INDEX IF NOT EXISTS ix_files_orphan_committed ON files (committed_at) WHERE status = 'committed' AND purpose IN ('assignment_submission', 'assignment_brief', 'announcement');
CREATE INDEX IF NOT EXISTS ix_cr_owner ON content_reports (owner_id) WHERE owner_id IS NOT NULL;
-- Foreign-key and account-merge/delete lookup indexes to avoid sequential scans.
CREATE INDEX IF NOT EXISTS ix_att_file ON attachments (file_id);
CREATE INDEX IF NOT EXISTS ix_eme_user ON exam_monitor_events (user_id);
CREATE INDEX IF NOT EXISTS ix_ems_user ON exam_monitor_signals (user_id);
CREATE INDEX IF NOT EXISTS ix_act_created_by ON activities (created_by);
CREATE INDEX IF NOT EXISTS ix_dr_author ON discussion_replies (author_id);
CREATE INDEX IF NOT EXISTS ix_dt_author ON discussion_topics (author_id);
CREATE INDEX IF NOT EXISTS ix_cm_student ON course_messages (student_id);
CREATE INDEX IF NOT EXISTS ix_cm_sender ON course_messages (sender_id);
CREATE INDEX IF NOT EXISTS ix_gm_user ON group_members (user_id);
CREATE INDEX IF NOT EXISTS ix_la_user ON learning_alerts (user_id);
