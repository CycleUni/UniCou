import { d1 } from '../pg';
/**
 * Deletion lists are kept by hand (jobs/purgeCourses.ts, services/accounts/deletion.ts) and most foreign keys are NO ACTION, so a new
 * table that points at a course or a user can break (or silently skip) a delete. These read the live schema against those lists.
 */
import { describe, expect, it } from 'vitest';
import { PURGED_TABLES } from '../../src/jobs/purgeCourses';
import { ERASED_USER_TABLES, RETAINED_USER_TABLES } from '../../src/services/accounts/deletion';

interface Fk {
  child: string;
  parent: string;
  action: string;
}

async function foreignKeys(): Promise<Fk[]> {
  return (
    await d1
      .prepare(
        `SELECT c.conrelid::regclass::text AS child, c.confrelid::regclass::text AS parent, c.confdeltype::text AS action
           FROM pg_constraint c WHERE c.contype = 'f' AND c.connamespace = 'public'::regnamespace`,
      )
      .all<Fk>()
  ).results;
}

describe('course purge: foreign keys', () => {
  // Rows kept on purpose when the course goes (see the header of jobs/purgeCourses.ts).
  const kept = ['audit_events'];

  it('every table with a foreign key to a purged table is purged too, or goes with ON DELETE CASCADE / SET NULL', async () => {
    const gaps = (await foreignKeys())
      .filter((f) => f.child !== f.parent && PURGED_TABLES.includes(f.parent) && f.action === 'a')
      .filter((f) => !PURGED_TABLES.includes(f.child) && !kept.includes(f.child))
      .map((f) => `${f.child} -> ${f.parent}`);
    expect(gaps).toEqual([]);
  });

  it('children are deleted before the parents they point at', async () => {
    const order = new Map(PURGED_TABLES.map((t, i) => [t, i] as const));
    const both = (await foreignKeys())
      .filter((f) => f.child !== f.parent && f.action === 'a')
      .filter((f) => order.has(f.child) && order.has(f.parent));
    expect(both.length).toBeGreaterThan(20); // the check is not vacuous
    const wrong = both
      .filter((f) => {
        const c = order.get(f.child);
        const p = order.get(f.parent);
        return c !== undefined && p !== undefined && c > p;
      })
      .map((f) => `${f.child} must come before ${f.parent}`);
    expect(wrong).toEqual([]);
  });
});

describe('account deletion: foreign keys to users', () => {
  it('every table pointing at a user is either erased or retained on purpose', async () => {
    const tables = [...new Set((await foreignKeys()).filter((f) => f.parent === 'users' && f.child !== 'users').map((f) => f.child))];
    const known = new Set([...ERASED_USER_TABLES, ...RETAINED_USER_TABLES]);
    expect(tables.filter((t) => !known.has(t))).toEqual([]);
    // And the lists name no table that is gone.
    expect([...known].filter((t) => !tables.includes(t))).toEqual([]);
  });
});

/**
 * Names, e-mail addresses, student numbers and device tokens that no foreign key to `users` leads to: copies inside JSON, notes
 * about somebody, and rows with a bare user id. For each, what deleteAccount does with it, or else why it may stay and until when.
 */
const PERSONAL_WITHOUT_KEY: Record<string, string> = {
  // Erased by deleteAccount.
  'live_activity_devices.device_token': 'goes with its device_tokens row (ON DELETE CASCADE)',
  'live_activity_devices.apns_token': 'goes with its device_tokens row (ON DELETE CASCADE)',
  'school_roster_syncs.summary_json': 'forgetAddress; the rest ROSTER_SYNC_RETENTION',
  'roster_diffs.added_json': 'forgetAddress; the newest ROSTER_DIFFS_KEEP of a course',
  'roster_diffs.removed_json': 'forgetAddress; the newest ROSTER_DIFFS_KEEP of a course',
  'roster_diffs.missing_json': 'forgetAddress; the newest ROSTER_DIFFS_KEEP of a course',
  'early_warning_reviews.reasons_json': 'deleted',
  'early_warning_reviews.note': 'deleted',
  'export_layouts.config_json': 'their own deleted; column choices only',
  'content_reports.note': 'deleted with reports by them and of them; one of a reply they wrote: REPORT_RETENTION once handled',
  'content_reports.snapshot': 'deleted with reports of their question sets',
  // Short-lived.
  'roster_imports.rows_json': 'ROSTER_IMPORT_RETENTION; committing it gives a deleted account nothing back (deleteAccount.test.ts)',
  'roster_imports.summary_json': 'ROSTER_IMPORT_RETENTION',
  'idempotency_keys.response': 'IDEMPOTENCY_TTL',
  'export_jobs.params_json': 'names a file could not hold: EXPORT_JOB_RETENTION',
  'ai_changes.title': 'their own deleted; of staff, about them: AI_CHANGE_RETENTION',
  'ai_changes.before_json': 'their own deleted; of staff, about them: AI_CHANGE_RETENTION',
  'ai_changes.after_json': 'their own deleted; of staff, about them: AI_CHANGE_RETENTION',
  'ai_changes.undo_json': 'their own deleted; of staff, about them: AI_CHANGE_RETENTION',
  'ai_changes.check_json': 'their own deleted; of staff, about them: AI_CHANGE_RETENTION',
  // The audit log, by its own retention.
  'audit_events.details_json': 'AUDIT_RETENTION_DAYS',
  'audit_events.ip': 'AUDIT_RETENTION_DAYS',
  'audit_events.ua': 'AUDIT_RETENTION_DAYS',
  // Course records (header of deletion.ts): until the activity or the course is deleted.
  'exam_windows.note': 'course record',
  'seb_events.user_agent': 'course record',
  'assignment_reveal_replies.note': 'course record',
  'peer_reviews.comment': 'course record',
  'assignment_submissions.links_json': 'course record, like the files handed in',
  'responses.answer_json': 'course record',
  'course_rosters.rows': "the course's own list, kept on purpose (SDD §22.89): SAVED_ROSTER_RETENTION",
};
/** JSON columns with nobody's name, address or number in them: settings, content, and bare ids. */
const IMPERSONAL_JSON: readonly string[] = [
  'import_courses.errors_json',
  'import_runs.counts_json',
  'import_runs.held_json',
  'import_sources.config_json',
  'activities.makeup_base_json',
  'activities.settings_json',
  'activities.tags_json',
  'activity_items.spec_json',
  'alert_settings.config_json',
  'assignment_reveal_replies.original_file_ids_json',
  'assignment_submissions.file_ids_json',
  'course_copies.files_json',
  'course_copies.result_json',
  'courses.periods_json',
  'courses.settings_json',
  'grade_schemes.config_json',
  'peer_criteria.descriptions_json',
  'platform_settings.value_json',
  'question_import_keys.result_json',
  'question_sets.history_json',
  'question_sets.items_json',
  'question_sets.progress_json',
  'roster_freezes.student_ids_json',
  'school_sso.claims_json',
  'school_sso.email_domains_json',
  'schools.periods_json',
  'schools.staff_affiliations_json',
  'schools.uniauth_domains_json',
  'score_corrections.key_after_json',
  'score_corrections.key_before_json',
  'seb_settings.bek_json',
  'seb_settings.ip_allow_json',
  'seb_settings.options_json',
  'seb_settings.tat_options_json',
  'submissions.assigned_json',
  'users.attendance_defaults_json',
  'users.dismissed_hints_json',
  'users.notify_prefs_json',
  'users.periods_json',
];

describe('account deletion: personal data without a foreign key', () => {
  const columns = async (where: string) =>
    (
      await d1
        .prepare(
          `SELECT table_name || '.' || column_name AS c FROM information_schema.columns WHERE table_schema = 'public' AND ${where} ORDER BY 1`,
        )
        .all<{ c: string }>()
    ).results.map((r) => r.c);
  const known = [...Object.keys(PERSONAL_WITHOUT_KEY), ...IMPERSONAL_JSON];

  it('every JSON column is said to hold personal data or not', async () => {
    const json = await columns(`(data_type IN ('json', 'jsonb') OR column_name LIKE '%\\_json')`);
    expect(json.length).toBeGreaterThan(40); // the check is not vacuous
    expect(json.filter((c) => !known.includes(c))).toEqual([]);
  });

  it('the lists name no column twice and none that is gone', async () => {
    const all = await columns('true');
    expect(known.filter((c, i) => !all.includes(c) || known.indexOf(c) !== i)).toEqual([]);
  });
});
