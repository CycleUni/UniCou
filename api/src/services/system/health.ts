/** GET /health probes (SDD §9.2 system). Routes must not touch db directly (SDD §5.1). */
import { sql } from 'drizzle-orm';
import { createDb } from '../../db';
import type { Env } from '../../env';
import { callAuth } from '../../lib/uniauthCall';

/** One round trip to the database; rejects when it is unreachable. */
export async function pingD1(env: Env): Promise<void> {
  await createDb(env.UNICOU_DB).execute(sql`SELECT 1`);
}

/**
 * The migrations this build expects (src/db/migrations). Keep in step when adding one: /health compares
 * schema_migrations against this list, so a deploy that skipped the migration step reports degraded
 * instead of failing later inside a queue consumer. Extra applied rows (a newer release) are fine.
 */
export const EXPECTED_MIGRATIONS: readonly string[] = [
  '0001_init.sql',
  '0002_super_admin.sql',
  '0003_push_web.sql',
  '0004_submission_files.sql',
  '0005_dismissed_hints.sql',
  '0006_assignment_file_retention.sql',
  '0007_attendance_review.sql',
  '0008_calendar_feed_token_hash.sql',
  '0009_uniauth_standing_version.sql',
  '0010_idempotency_keys.sql',
  '0011_notifications.sql',
  '0012_default_names.sql',
  '0013_course_dates.sql',
  '0014_question_sets.sql',
  '0015_files_course.sql',
  '0016_second_factor_method.sql',
  '0017_activity_image_retention.sql',
  '0018_question_set_sharing.sql',
  '0019_unused_indexes.sql',
  '0020_course_rosters.sql',
  '0021_timetable_history.sql',
  '0022_ai_changes.sql',
  '0023_exam_monitor_gaps.sql',
  '0024_question_set_pictures.sql',
  '0025_question_set_pictures_validate.sql',
  '0026_item_sections.sql',
  '0027_item_file_indexes.sql',
  '0028_submission_indexes.sql',
  '0029_beat_user_index.sql',
  '0030_scheduled_index.sql',
  '0031_user_avatar.sql',
  '0032_reveal_original_files.sql',
  '0033_question_set_history.sql',
  '0034_submission_links.sql',
  '0035_review_item_index.sql',
  '0036_perf_indexes.sql',
  '0037_self_teachers.sql',
  '0038_student_no_case.sql',
  '0039_student_no_origin.sql',
  '0040_student_no_taken.sql',
  '0041_audit_school.sql',
  '0042_deleted_list.sql',
  '0043_teacher_invites.sql',
  '0044_score_versions_appeals.sql',
  '0045_guest_follow.sql',
  '0046_school_import.sql',
  '0047_import_problems.sql',
];

/** Expected migrations not yet applied; rejects when schema_migrations cannot be read. */
export async function missingMigrations(env: Env): Promise<string[]> {
  const result: unknown = await createDb(env.UNICOU_DB).execute(sql`SELECT name FROM schema_migrations`);
  const rows = (Array.isArray(result) ? result : ((result as { rows?: unknown[] }).rows ?? [])) as { name?: unknown }[];
  const applied = new Set(rows.map((r) => String(r.name)));
  return EXPECTED_MIGRATIONS.filter((name) => !applied.has(name));
}

/**
 * UniAuth reachability through the service binding (external dependency, reported apart from core).
 * 'off' when accounts are local. ping proves the binding and entrypoint answer; it does not prove
 * UniAuth's own database, which is why this never gates the core status by itself.
 */
export async function pingUniauth(env: Env): Promise<'ok' | 'fail' | 'off'> {
  if (env.AUTH_BACKEND !== 'uniauth') return 'off';
  try {
    const r = await callAuth(() => env.UNICOU_AUTH.ping(), { name: 'ping' });
    return r.ok ? 'ok' : 'fail';
  } catch {
    return 'fail';
  }
}
