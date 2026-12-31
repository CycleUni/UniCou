/**
 * Course deletion, second half (SDD §12.5, 2026-12-18): a teacher's delete soft-deletes the course at once (services/courses/lifecycle.ts)
 * and the next cleanup removes EVERYTHING that was uploaded or generated for it, then the course row itself. There is no undo, so no
 * grace period. Nothing is kept except audit events (their own retention, no content).
 *
 * Per course, in this order (every step is idempotent, so a run that stops half way, by error or by budget, continues at the next):
 *  1. wait while a unit is still settling (open/closing/flushing activity or attendance sheet) or a course copy still reads the files;
 *  2. the big answer tables in chunks (responses, submissions, attendance records, exam monitor rows, SEB events);
 *  3. one transaction for every other row, children first (activities cascade to items, options, peer review, learning and decision rows);
 *  4. stored files: each `files` row of the course (any purpose or status, whatever file ids a submission's JSON lists) has its R2 object
 *     deleted before the row, then every object still under the course's prefixes (`c/`, `slides/` in the files bucket, `exports/` in
 *     the exports bucket) goes, rows or not;
 *  5. the course row.
 * A guest's `users` row goes with its guest row. Registered accounts are never touched, only their records in this course.
 */
import { and, eq, isNotNull, sql } from 'drizzle-orm';
import { courses, createDb, files, raw, runBatch, type Database, type Statement } from '../db';
import type { Env } from '../env';
import { log } from '../lib/log';
import { POLICY } from '../lib/policy';
import { inList } from '../lib/sql';
import { settleTeachersOf } from '../services/accounts/selfTeachers';

/** Statements one run may spend on chunked deletes and R2 pages (a Worker invocation has a subrequest ceiling). */
const RUN_BUDGET = 200;
const CHUNK = 5000;
const COURSES_PER_RUN = 3;
const LIVE_STATUSES = sql`('open','closing','flushing','flush_failed')`;

const acts = (cid: string) => sql`(SELECT id FROM activities WHERE course_id = ${cid})`;

/** Tables that can hold very many rows, with the condition that ties a row to the course. */
const bigTables = (cid: string) =>
  [
    ['responses', sql`activity_id IN ${acts(cid)}`],
    ['submissions', sql`activity_id IN ${acts(cid)}`],
    ['exam_monitor_events', sql`activity_id IN ${acts(cid)}`],
    ['exam_monitor_signals', sql`activity_id IN ${acts(cid)}`],
    ['exam_monitor_beats', sql`activity_id IN ${acts(cid)}`],
    ['seb_events', sql`activity_id IN ${acts(cid)}`],
    ['attendance_records', sql`attendance_id IN (SELECT id FROM attendance_sessions WHERE course_id = ${cid})`],
  ] as const;

/** Rows of the course that are small enough for one transaction, children before parents. */
function rowStatements(cid: string) {
  const a = acts(cid);
  const topics = sql`(SELECT id FROM discussion_topics WHERE course_id = ${cid})`;
  const assigns = sql`(SELECT id FROM assignments WHERE course_id = ${cid})`;
  const notes = sql`(SELECT id FROM announcements WHERE course_id = ${cid})`;
  const decks = sql`(SELECT id FROM slide_decks WHERE course_id = ${cid})`;
  const del = (table: string, where: ReturnType<typeof sql>): [string, Statement] => [
    table,
    raw(sql`DELETE FROM ${sql.identifier(table)} WHERE ${where}`),
  ];
  const byCourse = (table: string) => del(table, sql`course_id = ${cid}`);
  const steps: [string, Statement][] = [
    // Inbox snapshots naming this course (course_id carries no foreign key, so nothing cascades them);
    // first, before the guest accounts below go (notifications point at users).
    byCourse('notifications'),
    // Activities: what hangs off them without a cascade.
    del('score_correction_changes', sql`correction_id IN (SELECT id FROM score_corrections WHERE course_id = ${cid})`),
    byCourse('score_corrections'),
    del('score_version_rows', sql`version_id IN (SELECT id FROM score_versions WHERE course_id = ${cid})`),
    byCourse('score_versions'),
    byCourse('score_appeals'),
    del('exam_windows', sql`activity_id IN ${a}`),
    del('exam_item_assignments', sql`activity_id IN ${a}`),
    del('seb_logins', sql`activity_id IN ${a}`),
    del('seb_exemptions', sql`activity_id IN ${a}`),
    del('seb_settings', sql`activity_id IN ${a}`),
    del('activity_image_retention', sql`activity_id IN ${a}`),
    del('live_activity_devices', sql`activity_id IN ${a}`),
    del('slide_questions', sql`activity_id IN ${a} OR deck_id IN ${decks}`),
    // Public-play guests (and their synthetic accounts); nothing of theirs is left once the activities' answers are gone.
    [
      'guests',
      raw(sql`
      WITH g AS (DELETE FROM guests WHERE activity_id IN ${a} RETURNING id)
      DELETE FROM users WHERE id IN (SELECT id FROM g) AND email LIKE 'guest-%@guest.invalid'
        AND NOT EXISTS (SELECT 1 FROM responses r WHERE r.user_id = users.id)
        AND NOT EXISTS (SELECT 1 FROM submissions s WHERE s.user_id = users.id)`),
    ],
    byCourse('activities'),
    // Attendance.
    del('attendance_sessions', sql`course_id = ${cid}`),
    byCourse('attendance_schedules'),
    byCourse('class_sessions'),
    // Homework and announcements (attachments and submissions point at files, so they go before them).
    del('assignment_reveal_replies', sql`assignment_id IN ${assigns}`),
    del('assignment_reveals', sql`assignment_id IN ${assigns}`),
    del(
      'attachments',
      sql`(owner_type = 'assignment' AND owner_id IN ${assigns}) OR (owner_type = 'announcement' AND owner_id IN ${notes})`,
    ),
    del('assignment_submissions', sql`assignment_id IN ${assigns}`),
    del('assignment_file_retention', sql`assignment_id IN ${assigns}`),
    byCourse('assignments'),
    del('announcement_reads', sql`announcement_id IN ${notes}`),
    byCourse('announcements'),
    // Discussion, messages, alerts, grades.
    del('discussion_replies', sql`topic_id IN ${topics}`),
    byCourse('discussion_topics'),
    byCourse('course_messages'),
    byCourse('learning_alerts'),
    byCourse('early_warning_reviews'),
    byCourse('alert_settings'),
    byCourse('grade_schemes'),
    byCourse('export_layouts'),
    byCourse('question_import_keys'),
    byCourse('course_seen'),
    byCourse('content_reports'),
    // Slides rows (their page images are R2 objects under slides/{cid}/, removed with the files).
    del('slide_pages', sql`deck_id IN ${decks}`),
    byCourse('slide_decks'),
    // Roster.
    byCourse('roster_imports'),
    byCourse('course_rosters'),
    byCourse('roster_freezes'),
    byCourse('roster_diffs'),
    byCourse('import_courses'),
    byCourse('folders'),
    byCourse('group_members'),
    byCourse('groups'),
    byCourse('course_meetings'),
    byCourse('course_members'),
    byCourse('export_jobs'),
    del('course_copies', sql`source_course_id = ${cid} OR new_course_id = ${cid}`),
    byCourse('ai_changes'),
    byCourse('ai_change_dismissals'),
    del('cache_versions', sql`ns = ${`course:${cid}`}`),
  ];
  return steps;
}

/** Tables the activity delete takes along (ON DELETE CASCADE from `activities`, or from their `activity_items`). */
const CASCADED = [
  'activity_items',
  'activity_group_snapshots',
  'peer_criteria',
  'peer_targets',
  'peer_reviews',
  'activity_learning',
  'activity_explain',
  'decision_cards',
  'item_options',
  'review_states',
];

/** Every table this job empties for a course (test/jobs/purgeCourses.test.ts checks the schema against it, so a new table cannot be forgotten). */
export const PURGED_TABLES: readonly string[] = [
  ...bigTables('').map(([t]) => t),
  ...rowStatements('').map(([t]) => t),
  ...CASCADED,
  'files',
  'courses',
];

export interface CoursePurgeReport {
  /** Courses removed completely. */
  courses: number;
  /** Stored objects deleted (files rows and stray objects). */
  objects: number;
  /** Courses (or part of one) left for the next run. */
  backlog: boolean;
}

async function count(db: Database, query: ReturnType<typeof sql>): Promise<number> {
  return ((await db.execute(query)) as unknown as { count?: number }).count ?? 0;
}

/** Delete every object under [prefix] in [bucket]; false when the budget ran out first. */
async function deletePrefix(bucket: R2Bucket, prefix: string, budget: { left: number }): Promise<{ n: number; done: boolean }> {
  let n = 0;
  let cursor: string | undefined;
  for (;;) {
    if (budget.left <= 0) return { n, done: false };
    budget.left--;
    const page = await bucket.list({ prefix, limit: 1000, ...(cursor === undefined ? {} : { cursor }) });
    if (page.objects.length > 0) {
      budget.left--;
      await bucket.delete(page.objects.map((o) => o.key));
      n += page.objects.length;
    }
    if (!page.truncated) return { n, done: true };
    // The deleted keys are gone from the listing; the same cursor would skip a page.
    cursor = undefined;
  }
}

/** One course. Returns whether it is gone, and how many objects it removed. */
async function purgeCourse(env: Env, db: Database, cid: string, budget: { left: number }): Promise<{ done: boolean; objects: number }> {
  let objects = 0;
  // 2) answer tables in chunks.
  for (const [table, where] of bigTables(cid)) {
    for (;;) {
      if (budget.left <= 0) return { done: false, objects };
      budget.left--;
      const t = sql.identifier(table);
      const n = await count(db, sql`DELETE FROM ${t} WHERE ctid IN (SELECT ctid FROM ${t} WHERE ${where} LIMIT ${CHUNK})`);
      if (n < CHUNK) break;
    }
  }
  // 3) everything else. First, while the course still says who taught it, what that proves (SDD §22.108).
  await runBatch(db, [raw(settleTeachersOf(cid)), ...rowStatements(cid).map(([, st]) => st)]);
  // 4) files: R2 object first, then the row, so a failure leaves a row that points at what is left.
  for (;;) {
    if (budget.left <= 0) return { done: false, objects };
    budget.left--;
    const rows = await db
      .select({ id: files.id, r2_key: files.r2Key })
      .from(files)
      .where(eq(files.courseId, cid))
      .limit(POLICY.CRON_BATCH_LIMIT);
    if (rows.length === 0) break;
    await env.UNICOU_R2_FILES.delete(rows.map((r) => r.r2_key));
    await db.delete(files).where(
      and(
        eq(files.courseId, cid),
        inList(
          files.id,
          rows.map((r) => r.id),
        ),
      ),
    );
    objects += rows.length;
  }
  // Objects without a row: slides pages, exports, and anything a failed earlier delete or a lost row left behind.
  for (const [bucket, prefix] of [
    [env.UNICOU_R2_FILES, `c/${cid}/`],
    [env.UNICOU_R2_FILES, `slides/${cid}/`],
    [env.UNICOU_R2_EXPORTS, `exports/${cid}/`],
  ] as const) {
    const res = await deletePrefix(bucket, prefix, budget);
    objects += res.n;
    if (!res.done) return { done: false, objects };
  }
  // 5) the course itself (a row still pointing at it would refuse: then the run fails loudly and retries).
  await db.delete(courses).where(and(eq(courses.id, cid), isNotNull(courses.deletedAt)));
  return { done: true, objects };
}

/** Deleted courses whose settlement is over and that no copy job still reads. */
async function eligible(db: Database): Promise<string[]> {
  const rows = (await db.execute(sql`
    SELECT c.id FROM courses c
    WHERE c.deleted_at IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM activities a WHERE a.course_id = c.id AND a.status IN ${LIVE_STATUSES})
      AND NOT EXISTS (SELECT 1 FROM attendance_sessions s WHERE s.course_id = c.id AND s.status IN ${LIVE_STATUSES})
      AND NOT EXISTS (SELECT 1 FROM course_copies k WHERE k.source_course_id = c.id AND k.result_json IS NULL)
    ORDER BY c.deleted_at
    LIMIT ${COURSES_PER_RUN + 1}`)) as unknown as { id: string }[];
  return rows.map((r) => r.id);
}

export async function purgeDeletedCourses(env: Env, statements = RUN_BUDGET): Promise<CoursePurgeReport> {
  const db = createDb(env.UNICOU_DB);
  const ids = await eligible(db);
  const budget = { left: statements };
  const report: CoursePurgeReport = { courses: 0, objects: 0, backlog: ids.length > COURSES_PER_RUN };
  for (const cid of ids.slice(0, COURSES_PER_RUN)) {
    const res = await purgeCourse(env, db, cid, budget);
    report.objects += res.objects;
    if (res.done) {
      report.courses++;
      log('info', { msg: 'course.purged', course_id: cid, objects: res.objects });
    } else {
      report.backlog = true;
      break;
    }
  }
  return report;
}
